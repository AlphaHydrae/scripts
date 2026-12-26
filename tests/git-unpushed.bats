#!/usr/bin/env bats

setup() {
  SCRIPT="${BATS_TEST_DIRNAME}/../git-unpushed"
  cd "$BATS_TEST_TMPDIR"
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
  unset SYNCED_DIRS
  export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.com
  export GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.com
  # Submodules from a local path, and remotes of the ext transport (see
  # forge_remote).
  export GIT_CONFIG_COUNT=3 GIT_CONFIG_KEY_0=protocol.file.allow \
    GIT_CONFIG_VALUE_0=always GIT_CONFIG_KEY_1=init.defaultBranch \
    GIT_CONFIG_VALUE_1=main GIT_CONFIG_KEY_2=protocol.ext.allow \
    GIT_CONFIG_VALUE_2=always
}

# Creates repository <dir> with one commit, on a remote outside this machine.
pushed_repo() {
  git init --quiet "$1"
  git -C "$1" commit --quiet --allow-empty -m first
  git -C "$1" remote add origin git@example.com:repo.git
  git -C "$1" update-ref refs/remotes/origin/main HEAD
}

commit() {
  git -C "$1" commit --quiet --allow-empty -m "${2:-commit}"
}

@test "reports nothing for a repository that is pushed" {
  pushed_repo repo
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$output" = "repo: nothing to lose" ]
}

@test "counts uncommitted changes and untracked files" {
  pushed_repo repo
  echo a >repo/a
  echo b >repo/b
  git -C repo add a b
  git -C repo commit --quiet -m files
  git -C repo update-ref refs/remotes/origin/main HEAD
  echo changed >repo/a
  echo staged >repo/b
  git -C repo add b
  mkdir repo/new
  echo c >repo/new/c
  echo d >repo/d
  run "$SCRIPT"
  [ "$status" -eq 1 ]
  [ "$output" = "repo: 2 uncommitted, 2 untracked" ]
}

@test "ignores the configuration that hides untracked files" {
  pushed_repo repo
  git -C repo config status.showUntrackedFiles no
  echo a >repo/a
  run "$SCRIPT"
  [ "$output" = "repo: 1 untracked" ]
}

@test "counts changes hidden by assume-unchanged or skip-worktree" {
  pushed_repo repo
  echo a >repo/a
  echo b >repo/b
  echo c >repo/c
  git -C repo add a b c
  git -C repo commit --quiet -m files
  git -C repo update-ref refs/remotes/origin/main HEAD
  git -C repo update-index --assume-unchanged a c
  git -C repo update-index --skip-worktree b
  echo changed >repo/a
  echo changed >repo/b
  run "$SCRIPT"
  [ "$output" = "repo: 2 hidden by assume-unchanged or skip-worktree" ]
}

@test "only counts untracked links to synced directories" {
  pushed_repo repo
  mkdir -p synced/notes elsewhere
  echo key >synced/key
  # The synced directory is reached through another link.
  ln -s synced cloud
  ln -s ../cloud/notes repo/notes
  ln -s "${BATS_TEST_TMPDIR}/synced/key" repo/key
  ln -s ../synced/missing repo/broken
  ln -s ../elsewhere repo/other
  run "$SCRIPT" --synced cloud repo
  [ "$status" -eq 1 ]
  [ "$output" = "repo: 2 untracked (2 synced)" ]
  SYNCED_DIRS="/nowhere:${BATS_TEST_TMPDIR}/cloud" run "$SCRIPT" --verbose repo
  [ "${lines[0]}" = "repo: 2 untracked (2 synced)" ]
  [ "${lines[1]}" = "  changes:" ]
  [ "${lines[4]}" = "  synced links:" ]
  [ "${lines[5]}" = "    key -> ${BATS_TEST_TMPDIR}/synced/key" ]
  [ "${lines[6]}" = "    notes -> ../cloud/notes" ]
  [ "${#lines[@]}" -eq 7 ]
  rm repo/broken repo/other
  run "$SCRIPT" --synced=synced repo
  [ "$status" -eq 0 ]
  [ "$output" = "repo: nothing to lose (2 synced)" ]
  run "$SCRIPT" --quiet --synced=synced repo
  [ "$output" = "" ]
}

@test "counts the usual sync locations of macOS as synced" {
  export HOME="${BATS_TEST_TMPDIR}/home"
  mkdir -p "${HOME}/Library/CloudStorage/Dropbox" "${HOME}/Library/Mobile Documents/x"
  pushed_repo repo
  ln -s "${HOME}/Library/CloudStorage/Dropbox" repo/dropbox
  ln -s "${HOME}/Library/Mobile Documents/x" repo/icloud
  run "$SCRIPT" repo
  [ "$output" = "repo: nothing to lose (2 synced)" ]
}

@test "counts stashes" {
  pushed_repo repo
  echo a >repo/a
  git -C repo stash push --quiet --include-untracked
  echo b >repo/b
  git -C repo stash push --quiet --include-untracked
  run "$SCRIPT"
  [ "$output" = "repo: 2 stashed" ]
}

@test "counts the commits of a branch that are on no remote" {
  pushed_repo repo
  commit repo
  commit repo
  run "$SCRIPT"
  [ "$status" -eq 1 ]
  [ "$output" = "repo: main ↑2" ]
}

@test "does not report a branch without upstream whose commits are pushed" {
  pushed_repo repo
  git -C repo branch other
  commit repo
  git -C repo update-ref refs/remotes/origin/elsewhere HEAD
  run "$SCRIPT"
  [ "$output" = "repo: nothing to lose" ]
}

@test "reports a branch contained in another unpushed branch" {
  pushed_repo repo
  commit repo
  git -C repo branch feature/one
  commit repo
  run "$SCRIPT"
  [ "$output" = "repo: feature/one ↑1, main ↑2" ]
}

@test "reports every commit of a repository without remote" {
  git init --quiet repo
  commit repo
  commit repo
  run "$SCRIPT"
  [ "$output" = "repo: main ↑2" ]
}

@test "does not count remotes on this machine" {
  pushed_repo repo
  commit repo
  git -C repo remote add backup /somewhere/repo.git
  git -C repo update-ref refs/remotes/backup/main HEAD
  git -C repo remote add other file:///somewhere/repo.git
  git -C repo update-ref refs/remotes/other/main HEAD
  git -C repo remote add relative ../repo.git
  git -C repo update-ref refs/remotes/relative/main HEAD
  run "$SCRIPT"
  [ "$output" = "repo: main ↑1, 3 local-remote branches ↑1" ]
}

@test "counts the remotes outside this machine, whatever their URL" {
  pushed_repo repo
  git -C repo remote remove origin
  for url in https://example.com/repo.git ssh://example.com/repo.git \
    example.com:repo.git git@example.com:path/repo.git; do
    git -C repo commit --quiet --allow-empty -m commit
    git -C repo remote add "remote${#url}" "$url"
    git -C repo update-ref "refs/remotes/remote${#url}/main" HEAD
    run "$SCRIPT"
    [ "$output" = "repo: nothing to lose" ]
  done
}

@test "groups tags and other refs on no remote" {
  pushed_repo repo
  git -C repo tag pushed
  git -C repo update-ref refs/vm/dev/main HEAD
  git -C repo checkout --quiet --detach
  commit repo
  git -C repo tag -a -m message annotated
  git -C repo update-ref refs/vm/dev/feature HEAD
  git -C repo tag tree "HEAD^{tree}"
  git -C repo checkout --quiet main
  run "$SCRIPT"
  [ "$output" = "repo: tag tree (a tree), 1 tag ↑1, 1 other ref ↑1" ]
}

@test "reports the commits of a detached HEAD that are on no ref" {
  pushed_repo repo
  git -C repo checkout --quiet --detach
  run "$SCRIPT"
  [ "$output" = "repo: nothing to lose" ]
  commit repo
  commit repo
  run "$SCRIPT"
  [ "$output" = "repo: detached HEAD ↑2" ]
  git -C repo branch saved
  run "$SCRIPT"
  [ "$output" = "repo: saved ↑2" ]
}

@test "checks linked worktrees, wherever they are" {
  pushed_repo repo
  mkdir outside
  git -C repo worktree add --quiet --detach "$BATS_TEST_TMPDIR/outside/tree"
  echo a >outside/tree/a
  commit outside/tree
  cd repo
  run "$SCRIPT"
  [ "${lines[0]}" = ".: nothing to lose" ]
  [ "${lines[1]}" = "${BATS_TEST_TMPDIR}/outside/tree (worktree of .): 1 untracked, detached HEAD ↑1" ]
  [ "${#lines[@]}" -eq 2 ]
}

@test "checks a repository once when several of its worktrees are found" {
  pushed_repo repo
  git -C repo worktree add --quiet --detach ../tree
  run "$SCRIPT"
  [ "${lines[0]}" = "repo: nothing to lose" ]
  [ "${lines[1]}" = "tree (worktree of repo): nothing to lose" ]
  [ "${#lines[@]}" -eq 2 ]
}

@test "checks bare repositories" {
  git init --quiet --bare bare.git
  pushed_repo repo
  git -C repo push --quiet "$BATS_TEST_TMPDIR/bare.git" main
  run "$SCRIPT"
  [ "${lines[0]}" = "bare.git: main ↑1" ]
  [ "${lines[1]}" = "repo: nothing to lose" ]
}

@test "checks the worktrees of bare repositories, wherever the search starts" {
  git init --quiet --bare bare.git
  git -C bare.git worktree add --quiet --orphan -b main ../tree
  commit tree
  git -C bare.git remote add origin git@example.com:repo.git
  git -C bare.git update-ref refs/remotes/origin/main main
  echo a >tree/a
  for dir in . bare.git tree; do
    run "$SCRIPT" "$dir"
    [ "${lines[0]}" = "bare.git: nothing to lose" ]
    [ "${lines[1]}" = "tree (worktree of bare.git): 1 untracked" ]
    [ "${#lines[@]}" -eq 2 ]
  done
}

@test "checks submodules, and nested repositories on their own" {
  pushed_repo sub
  pushed_repo repo
  git -C repo submodule --quiet add "$BATS_TEST_TMPDIR/sub" sub
  git -C repo commit --quiet -m submodule
  git -C repo update-ref refs/remotes/origin/main HEAD
  echo a >repo/sub/a
  pushed_repo repo/nested
  run "$SCRIPT" repo
  [ "${lines[0]}" = "repo: nothing to lose" ]
  [ "${lines[1]}" = "repo/nested: nothing to lose" ]
  # The submodule's remote is on this machine.
  [ "${lines[2]}" = "repo/sub: 1 untracked, main ↑1, 1 local-remote branch ↑1" ]
  [ "${#lines[@]}" -eq 3 ]
}

@test "checks submodules that are not checked out" {
  pushed_repo sub
  pushed_repo repo
  git -C repo submodule --quiet add "$BATS_TEST_TMPDIR/sub" sub
  git -C repo commit --quiet -m submodule
  git -C repo update-ref refs/remotes/origin/main HEAD
  git -C repo/sub remote set-url origin git@example.com:sub.git
  git -C repo/sub update-ref refs/remotes/origin/main HEAD
  commit repo/sub
  git -C repo submodule --quiet deinit --force sub
  run "$SCRIPT" repo
  [ "$status" -eq 1 ]
  [ "${lines[0]}" = "repo: nothing to lose" ]
  [ "${lines[1]}" = "repo/.git/modules/sub (submodule not checked out): main ↑1" ]
  [ "${#lines[@]}" -eq 2 ]
}

@test "checks submodules whose worktree was deleted" {
  pushed_repo sub
  pushed_repo repo
  git -C repo submodule --quiet add "$BATS_TEST_TMPDIR/sub" group/sub
  git -C repo commit --quiet -m submodule
  git -C repo update-ref refs/remotes/origin/main HEAD
  git -C repo/group/sub remote remove origin
  git clone --quiet --bare sub forge.git
  forge_remote repo/group/sub origin forge.git
  commit repo/group/sub
  rm -r repo/group
  git -C repo update-index --assume-unchanged group/sub
  run "$SCRIPT" repo
  [ "$status" -eq 1 ]
  [ "${lines[0]}" = "repo: nothing to lose" ]
  [ "${lines[1]}" = "repo/.git/modules/group/sub (submodule not checked out): main ↑2" ]
  [ "${#lines[@]}" -eq 2 ]
  # Fetching works too: the first commit is on the remote.
  git -C repo remote remove origin
  run "$SCRIPT" --fetch repo
  [ "$status" -eq 1 ]
  [[ "$output" == *"repo/.git/modules/group/sub (submodule not checked out): main ↑1"* ]]
  [[ "$output" != *"not fetched"* ]]
}

@test "reports a submodule moved to another commit" {
  pushed_repo sub
  pushed_repo repo
  git -C repo submodule --quiet add "$BATS_TEST_TMPDIR/sub" sub
  git -C repo commit --quiet -m submodule
  git -C repo update-ref refs/remotes/origin/main HEAD
  git -C repo/sub update-ref refs/remotes/origin/main HEAD
  commit repo/sub
  git -C repo/sub update-ref refs/remotes/origin/main HEAD
  run "$SCRIPT" repo
  [[ "$output" == *"repo: 1 uncommitted"* ]]
}

# Gives repository <dir> a remote <name> outside this machine, as far as the
# script can tell, which fetches from bare repository <forge> on this machine
# (to leave out of the directories checked).
forge_remote() {
  git -C "$1" remote add "$2" "ext::git %s ${BATS_TEST_TMPDIR}/$3"
}

@test "fetches before checking with --fetch" {
  pushed_repo repo
  git -C repo remote remove origin
  commit repo
  git clone --quiet --bare repo forge.git
  forge_remote repo forge forge.git
  git -C repo checkout --quiet -b feature
  commit repo
  git -C repo checkout --quiet main
  # As if the branch had been pushed, then deleted on the forge.
  git -C repo update-ref refs/remotes/forge/feature feature
  run "$SCRIPT" repo
  [ "$output" = "repo: nothing to lose" ]
  run "$SCRIPT" --fetch repo
  [ "$status" -eq 1 ]
  [ "$output" = "repo: feature ↑1" ]
  [ "$(git -C repo rev-parse refs/remotes/forge/main)" = "$(git -C repo rev-parse main)" ]
}

@test "counts the tags of remotes, and their commits, as pushed with --fetch" {
  pushed_repo repo
  git -C repo remote remove origin
  git clone --quiet --bare repo forge.git
  forge_remote repo forge forge.git
  # Tags of commits that are on no branch, as when it was deleted.
  git -C repo checkout --quiet --detach
  commit repo
  git -C repo tag light
  commit repo
  git -C repo tag -a -m annotated annotated
  git -C repo tag blob "$(echo content | git -C repo hash-object -w --stdin)"
  git -C repo push --quiet "${BATS_TEST_TMPDIR}/forge.git" --tags
  git -C repo checkout --quiet main
  run "$SCRIPT" --fetch repo
  [ "$status" -eq 0 ]
  [ "$output" = "repo: nothing to lose" ]
  # Without a fetch, which tags are on the remote is unknown.
  run "$SCRIPT" repo
  [ "$status" -eq 1 ]
  [[ "$output" == *"2 tags ↑2"* ]]
  # A tag that was never pushed, and one that is not the same on the remote.
  git -C repo checkout --quiet annotated
  commit repo
  git -C repo tag unpushed
  commit repo
  git -C repo tag --force light
  git -C repo checkout --quiet main
  run "$SCRIPT" --fetch --verbose repo
  [ "$status" -eq 1 ]
  [ "${lines[0]}" = "repo: 2 tags ↑2" ]
  [ "${lines[1]}" = "  tag light: 2 commit(s) on no remote" ]
  [ "${lines[2]}" = "  tag unpushed: 1 commit(s) on no remote" ]
  [ "${#lines[@]}" -eq 3 ]
}

@test "does not count the tags of remotes on this machine as pushed" {
  pushed_repo repo
  git clone --quiet --bare repo local.git
  git -C repo remote set-url origin "${BATS_TEST_TMPDIR}/local.git"
  git -C repo tag v1
  git -C repo push --quiet origin v1
  run "$SCRIPT" --fetch repo
  [ "$status" -eq 1 ]
  [[ "$output" == *"1 tag ↑1"* ]]
}

@test "fetches only repositories with commits at risk with --auto-fetch" {
  # Every fetch would fail.
  export GIT_SSH_COMMAND=false
  pushed_repo changed
  touch changed/file
  pushed_repo pushed
  pushed_repo stashed
  echo content >stashed/file
  git -C stashed stash --quiet --include-untracked
  run "$SCRIPT" --auto-fetch
  [ "$status" -eq 1 ]
  [ "${lines[0]}" = "changed: 1 untracked" ]
  [ "${lines[1]}" = "pushed: nothing to lose" ]
  [ "${lines[2]}" = "stashed: 1 stashed" ]
  [ "${#lines[@]}" -eq 3 ]
  commit pushed
  run "$SCRIPT" --auto-fetch
  [ "$status" -eq 2 ]
  [[ "$output" == *"cannot fetch every remote of "*"/pushed/.git: "* ]]
  [[ "$output" == *"pushed: main ↑1 (not fetched)"* ]]
  [[ "$output" == *"stashed: 1 stashed"* ]]
  [[ "$output" != *"stashed: 1 stashed (not fetched)"* ]]
  run "$SCRIPT" --fetch --auto-fetch changed
  [[ "$output" == *"changed: 1 untracked (not fetched)"* ]]
}

@test "leaves out what is on a remote after all with --auto-fetch" {
  local repo
  for repo in branch tag blob detached; do
    pushed_repo "$repo"
    git -C "$repo" remote remove origin
    git clone --quiet --bare "$repo" "forges/${repo}.git"
    forge_remote "$repo" forge "forges/${repo}.git"
    git -C "$repo" update-ref refs/remotes/forge/main main
  done
  commit branch
  git -C branch push --quiet "${BATS_TEST_TMPDIR}/forges/branch.git" main
  git -C tag checkout --quiet --detach
  commit tag
  git -C tag tag v1
  git -C tag push --quiet "${BATS_TEST_TMPDIR}/forges/tag.git" v1
  git -C tag checkout --quiet main
  git -C blob tag key "$(echo content | git -C blob hash-object -w --stdin)"
  git -C blob push --quiet "${BATS_TEST_TMPDIR}/forges/blob.git" key
  git -C detached checkout --quiet --detach
  commit detached
  git -C detached push --quiet "${BATS_TEST_TMPDIR}/forges/detached.git" \
    HEAD:refs/heads/feature
  run "$SCRIPT" branch tag blob detached
  [ "$status" -eq 1 ]
  [[ "$output" != *"nothing to lose"* ]]
  run "$SCRIPT" --auto-fetch --quiet branch tag blob detached
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}

@test "fetches no remote on this machine, or that git fetch --all leaves out" {
  pushed_repo repo
  git -C repo remote remove origin
  git clone --quiet --bare repo forge.git
  forge_remote repo skipped forge.git
  git -C repo config remote.skipped.skipFetchAll true
  forge_remote repo unfetched forge.git
  git -C repo config --unset remote.unfetched.fetch
  git -C repo remote add local "${BATS_TEST_TMPDIR}/forge.git"
  run "$SCRIPT" --fetch repo
  [ "$status" -eq 1 ]
  [ "$output" = "repo: main ↑1" ]
  [ -z "$(git -C repo for-each-ref refs/remotes/skipped refs/remotes/unfetched refs/remotes/local)" ]
}

@test "checks a repository that cannot be fetched as of its last fetch" {
  pushed_repo repo
  export GIT_SSH_COMMAND=false
  pushed_repo other
  run "$SCRIPT" --fetch
  [ "$status" -eq 2 ]
  [[ "$output" == *"cannot fetch every remote of "*"/repo/.git: checked as of its last fetch"* ]]
  [[ "$output" == *"repo: nothing to lose (not fetched)"* ]]
}

@test "lists only what would be lost with --quiet" {
  pushed_repo clean
  pushed_repo dirty
  echo a >dirty/a
  run "$SCRIPT" --quiet
  [ "$status" -eq 1 ]
  [ "$output" = "dirty: 1 untracked" ]
  run "$SCRIPT" -q clean
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}

@test "lists tags and other refs one by one with --verbose" {
  pushed_repo repo
  git -C repo checkout --quiet --detach
  commit repo one
  git -C repo tag v1
  git -C repo update-ref refs/vm/dev/main HEAD
  commit repo two
  git -C repo tag v2
  git -C repo checkout --quiet main
  run "$SCRIPT" --verbose
  [ "${lines[0]}" = "repo: 2 tags ↑2, 1 other ref ↑1" ]
  [ "${lines[1]}" = "  tag v1: 1 commit(s) on no remote" ]
  [ "${lines[2]}" = "  tag v2: 2 commit(s) on no remote" ]
  [ "${lines[3]}" = "  refs/vm/dev/main: 1 commit(s) on no remote" ]
  [[ "${lines[4]}" =~ ^\ \ \ \ [0-9a-f]+\ one$ ]]
  [ "${#lines[@]}" -eq 5 ]
}

@test "lists files, stashes and commits with --verbose" {
  pushed_repo repo
  echo a >repo/a
  git -C repo stash push --quiet --include-untracked -m wip
  commit repo "unpushed work"
  echo 'b c' >"repo/b c"
  run "$SCRIPT" -v
  [ "${lines[0]}" = "repo: 1 untracked, main ↑1, 1 stashed" ]
  [ "${lines[1]}" = "  changes:" ]
  [ "${lines[2]}" = "    ?? b c" ]
  [ "${lines[3]}" = "  main: 1 commit(s) on no remote" ]
  [[ "${lines[4]}" =~ ^\ \ \ \ [0-9a-f]+\ unpushed\ work$ ]]
  [ "${lines[5]}" = "  stashes:" ]
  [ "${lines[6]}" = "    stash@{0}: On main: wip" ]
  [ "${#lines[@]}" -eq 7 ]
}

@test "checks several directories, with spaces in their names" {
  pushed_repo "one dir/repo"
  pushed_repo two
  run "$SCRIPT" "$BATS_TEST_TMPDIR/one dir" two
  [ "${lines[0]}" = "one dir/repo: nothing to lose" ]
  [ "${lines[1]}" = "two: nothing to lose" ]
}

@test "fails on a broken repository, and goes on with the others" {
  mkdir broken
  echo "gitdir: /nowhere" >broken/.git
  pushed_repo repo
  run "$SCRIPT"
  [ "$status" -eq 2 ]
  [[ "$output" == *"broken/.git: not a valid Git repository"* ]]
  [[ "$output" == *"repo: nothing to lose"* ]]
}

@test "fails on an unknown option" {
  run "$SCRIPT" --nope
  [ "$status" -eq 2 ]
}

@test "does not color the output when it is not a terminal" {
  pushed_repo repo
  run "$SCRIPT"
  [[ "$output" != *$'\033'* ]]
}
