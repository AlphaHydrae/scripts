# Random Shell Scripts

* `git-ignore-list` - Lists `.gitignore` patterns and where they are used, to
  help identify configuration files you might need to back up.
* `git-status-report` - Lists what would be lost from the Git repositories
  under a directory if the machine died with no backup: uncommitted changes,
  untracked files, stashes, and commits that are on no remote outside the
  machine. Run `git-status-report --help` for details.

  > **WARNING:** this script does not check ignored files. Use `git-ignore-list`
  > to identify files ignored by Git that you might want to back up.

## Tests

The tests use [Bats](https://github.com/bats-core/bats-core) (see
`.tool-versions`):

    bats tests

## License

[The MIT License](https://opensource.org/licenses/MIT)
