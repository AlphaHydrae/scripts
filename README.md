# Random Shell Scripts

* `git-ignore-list` - Lists the files that Git ignores in the repositories
  under a directory, with their size, to find those worth backing up (e.g.
  `.env` files, or what is in an ignored `tmp/` directory). What can be rebuilt,
  like `node_modules`, is skipped. Run `git-ignore-list --help` for details.
* `git-unpushed` - Lists what would be lost from the Git repositories
  under a directory if the machine died with no backup: uncommitted changes,
  untracked files, stashes, and commits that are on no remote outside the
  machine. Run `git-unpushed --help` for details.

  > **WARNING:** this script does not check ignored files. Use `git-ignore-list`
  > to identify files ignored by Git that you might want to back up.

## Tests

The tests use [Bats](https://github.com/bats-core/bats-core) (see
`.tool-versions`):

    bats tests

## License

[The MIT License](https://opensource.org/licenses/MIT)
