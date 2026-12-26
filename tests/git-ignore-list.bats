#!/usr/bin/env bats

setup() {
  SCRIPT="${BATS_TEST_DIRNAME}/../git-ignore-list"
  cd "$BATS_TEST_TMPDIR"
  export HOME="${BATS_TEST_TMPDIR}/home" XDG_CONFIG_HOME=""
  unset SYNCED_DIRS
  mkdir "$HOME"
  export GIT_CONFIG_GLOBAL="${HOME}/.gitconfig" GIT_CONFIG_NOSYSTEM=1
  export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.com
  export GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.com
  # Global ignores would come from ~/.config/git/ignore otherwise.
  git config --global core.excludesFile "${HOME}/global-ignore"
  touch "${HOME}/global-ignore"
}

# Creates repository <dir> that ignores <pattern>...
repo() {
  local dir="$1"
  shift
  git init --quiet "$dir"
  printf '%s\n' "$@" >"${dir}/.gitignore"
}

# Creates files <path>... with some content.
files() {
  local path
  for path in "$@"; do
    mkdir -p "$(dirname "$path")"
    echo content >"$path"
  done
}

# Prints the output without the size column.
names() {
  printf '%s\n' "$output" | sed -E 's/^ {0,6}[0-9.]+[KMG?]  |^ {10}/  /'
}

@test "reports a repository that ignores nothing" {
  repo repo
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$output" = "repo: nothing ignored" ]
}

@test "lists ignored files and directories, with their size" {
  repo repo .env tmp/ '*.log'
  files repo/.env repo/tmp/a repo/sub/app.log repo/sub/kept repo/kept
  head -c 3000000 /dev/zero >repo/tmp/big
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "repo: 3 ignored" ]
  [[ "${lines[1]}" =~ ^\ +[0-9]+K\ \ \.env$ ]]
  [[ "${lines[2]}" =~ ^\ +[0-9]+K\ \ sub/app\.log$ ]]
  [[ "${lines[3]}" =~ ^\ +2\.[89]M\ \ tmp/$ ]]
  [[ "${lines[4]}" =~ ^\ +[0-9]+K\ \ \ \ a$ ]]
  [[ "${lines[5]}" =~ ^\ +2\.[89]M\ \ \ \ big$ ]]
  [ "${#lines[@]}" -eq 6 ]
}

@test "uses the rules of .git/info/exclude and core.excludesFile" {
  repo repo
  echo local.txt >repo/.git/info/exclude
  echo global.txt >"${HOME}/global-ignore"
  files repo/local.txt repo/global.txt
  run "$SCRIPT"
  [ "$(names)" = "repo: 2 ignored
  global.txt
  local.txt" ]
}

@test "does not list empty ignored directories" {
  repo repo empty/
  mkdir repo/empty
  run "$SCRIPT"
  [ "$output" = "repo: nothing ignored" ]
}

@test "does not list ignored directories that only hold a .DS_Store file" {
  repo repo finder/ rebuilt/ mixed/
  files repo/finder/.DS_Store repo/rebuilt/node_modules/m \
    repo/mixed/.DS_Store repo/mixed/a
  run "$SCRIPT"
  [ "$(names)" = "repo: 2 ignored
  mixed/
    a
  rebuilt/" ]
  run "$SCRIPT" --no-skip
  [[ "$(names)" == *"  finder/
    .DS_Store"* ]]
  run "$SCRIPT" --verbose
  [[ "$(names)" == *"  finder/  (.gitignore:1: finder/)
    .DS_Store (skipped)"* ]]
}

@test "lists the inside of ignored directories as deep as --depth says" {
  repo repo tmp/
  files repo/tmp/a/b/c repo/tmp/d
  run "$SCRIPT"
  [ "$(names)" = "repo: 1 ignored
  tmp/
    a/
    d" ]
  run "$SCRIPT" --depth 0
  [ "$(names)" = "repo: 1 ignored
  tmp/" ]
  run "$SCRIPT" -d 3
  [ "$(names)" = "repo: 1 ignored
  tmp/
    a/
      b/
        c
    d" ]
}

@test "skips what can be rebuilt, inside ignored directories too" {
  repo repo node_modules/ tmp/ '*.pyc' .env
  files repo/node_modules/m repo/web/node_modules/m repo/x.pyc repo/tmp/node_modules/m \
    repo/tmp/a repo/.env
  run "$SCRIPT"
  [ "$(names)" = "repo: 2 ignored (3 skipped)
  .env
  tmp/
    a" ]
  run "$SCRIPT" -v
  [[ "$(names)" == *"    node_modules/ (skipped)"* ]]
  [[ "$(names)" == *"  web/node_modules/ (skipped)"* ]]
}

@test "lists what is ignored inside directories that no rule ignores" {
  repo repo '*.log'
  # One untracked, one with only ignored files.
  files repo/logs/a.log repo/logs/kept repo/other/deep/b.log
  run "$SCRIPT" -v
  [ "$(names)" = "repo: 2 ignored
  logs/a.log  (.gitignore:1: *.log)
  other/deep/b.log  (.gitignore:1: *.log)" ]
}

@test "reports a repository that only ignores what is skipped" {
  repo repo node_modules/
  files repo/node_modules/m
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$output" = "repo: nothing ignored (1 skipped)" ]
}

@test "changes the skip list with --skip, --no-skip and the configuration" {
  repo repo node_modules/ cache/ dist/
  files repo/node_modules/m repo/cache/c repo/dist/d
  run "$SCRIPT" --skip cache -d 0
  [ "$(names)" = "repo: nothing ignored (3 skipped)" ]
  run "$SCRIPT" --no-skip -d 0
  [ "$(names)" = "repo: 3 ignored
  cache/
  dist/
  node_modules/" ]
  mkdir -p "${HOME}/.config/git-ignore-list"
  printf '# Comment\ncach*\n!dist\n' >"${HOME}/.config/git-ignore-list/skip"
  run "$SCRIPT" -d 0
  [ "$(names)" = "repo: 1 ignored (2 skipped)
  dist/" ]
}

@test "only counts links to synced directories" {
  repo repo key notes secrets/ broken other
  mkdir -p synced/notes elsewhere
  echo key >synced/key
  # The synced directory is reached through another link.
  ln -s synced cloud
  ln -s ../cloud/notes repo/notes
  ln -s "${BATS_TEST_TMPDIR}/synced/key" repo/key
  ln -s ../synced/missing repo/broken
  ln -s ../elsewhere repo/other
  mkdir repo/secrets
  ln -s ../../synced/key repo/secrets/key
  echo a >repo/secrets/a
  run "$SCRIPT" --synced cloud
  [ "$status" -eq 0 ]
  [ "$(names)" = "$(printf '%s\n' "repo: 3 ignored (2 synced)" \
    "  broken" "  other" "  secrets/" "    a")" ]
  SYNCED_DIRS="/nowhere:${BATS_TEST_TMPDIR}/cloud" run "$SCRIPT" --verbose
  [[ "$output" == *"key -> ${BATS_TEST_TMPDIR}/synced/key (synced)"* ]]
  [[ "$output" == *"notes -> ../cloud/notes (synced)"* ]]
  [[ "$output" == *"key -> ../../synced/key (synced)"* ]]
}

@test "counts the usual sync locations of macOS as synced" {
  mkdir -p "${HOME}/Library/CloudStorage/Dropbox" "${HOME}/Library/Mobile Documents/x"
  repo repo dropbox icloud
  ln -s "${HOME}/Library/CloudStorage/Dropbox" repo/dropbox
  ln -s "${HOME}/Library/Mobile Documents/x" repo/icloud
  run "$SCRIPT"
  [ "$output" = "repo: nothing ignored (2 synced)" ]
}

@test "names repositories inside ignored directories, which are listed on their own" {
  repo repo tmp/ nested/
  git init --quiet repo/tmp/clone
  git init --quiet repo/nested
  files repo/tmp/clone/file repo/tmp/notes
  run "$SCRIPT"
  [ "$(names)" = "repo: 2 ignored
  nested/ (repository, listed on its own)
  tmp/
    clone/ (repository, listed on its own)
    notes
repo/nested: nothing ignored
repo/tmp/clone: nothing ignored" ]
}

@test "lists ${MAX_ENTRIES:-20} entries per directory, all with --verbose" {
  repo repo tmp/
  for i in $(seq 10 34); do files "repo/tmp/f${i}"; done
  mkdir repo/tmp/node_modules
  run "$SCRIPT"
  [ "${#lines[@]}" -eq 23 ]
  [ "$(names | tail -n 2)" = "    f29
    and 5 more (see --verbose)" ]
  run "$SCRIPT" -v
  [ "${#lines[@]}" -eq 28 ]
}

@test "shows the rule that ignores each file with --verbose" {
  repo repo '*.env'
  echo local.txt >repo/.git/info/exclude
  files repo/a.env repo/local.txt
  run "$SCRIPT" --verbose
  [ "$(names)" = "repo: 2 ignored
  a.env  (.gitignore:1: *.env)
  local.txt  (.git/info/exclude:1: local.txt)" ]
}

@test "lists only the repositories with ignored files with --quiet" {
  repo clean
  repo dirty .env
  files dirty/.env
  run "$SCRIPT" -q
  [ "$status" -eq 0 ]
  [ "$(names)" = "dirty: 1 ignored
  .env" ]
}

@test "checks linked worktrees and submodules" {
  repo repo .env
  git -C repo add .gitignore
  git -C repo commit --quiet -m ignore
  git -C repo worktree add --quiet ../tree
  files tree/.env
  repo sub .env
  git -C sub add .gitignore
  git -C sub commit --quiet -m ignore
  git -C repo -c protocol.file.allow=always submodule --quiet add "${BATS_TEST_TMPDIR}/sub" sub
  files repo/sub/.env
  run "$SCRIPT" repo tree
  [ "$(names)" = "repo: nothing ignored
repo/sub: 1 ignored
  .env
tree: 1 ignored
  .env" ]
}

@test "handles names with spaces and odd characters" {
  repo "my repo" '*.txt' 'tmp dir/'
  files "my repo/a b.txt" "my repo/tmp dir/\$x *" "my repo/\\#c.txt"
  run "$SCRIPT"
  [ "$(names)" = "my repo: 3 ignored
  \\#c.txt
  a b.txt
  tmp dir/
    \$x *" ]
}

@test "lists ignored directories that cannot be read, and fails" {
  [ "$(id -u)" -ne 0 ] || skip "root can read any directory"
  repo repo locked/ tmp/
  files repo/locked/key repo/tmp/a
  chmod 000 repo/locked
  run "$SCRIPT" --depth 0
  chmod 755 repo/locked
  [ "$status" -eq 2 ]
  [[ "$output" == *"cannot read ${BATS_TEST_TMPDIR}/repo/locked/"* ]]
  [[ "$output" == *"repo: 2 ignored"* ]]
  [[ "$output" == *"       ?  locked/ (cannot be read)"* ]]
}

@test "fails on a broken repository, and goes on with the others" {
  mkdir broken
  echo "gitdir: /nowhere" >broken/.git
  repo repo
  run "$SCRIPT"
  [ "$status" -eq 2 ]
  [[ "$output" == *"broken/.git: not a valid Git repository"* ]]
  [[ "$output" == *"repo: nothing ignored"* ]]
}

@test "fails on invalid options" {
  run "$SCRIPT" --nope
  [ "$status" -eq 2 ]
  run "$SCRIPT" --depth x
  [ "$status" -eq 2 ]
  run "$SCRIPT" --depth
  [ "$status" -eq 2 ]
}
