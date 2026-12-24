# rbackup

A small wrapper around [rclone](https://rclone.org) that runs backups described in a YAML
file. You define **backup sets**: a source folder, one or more destinations, and the files or
folders under the source to back up. rbackup turns each set into the rclone commands you
would otherwise write by hand in a shell script.

```
$ rbackup list
photography
    Photomator library -> NAS and MEGA S4 (encrypted)
    copy: ~/Photography (whole source) -> nas, mega-s4
home
    Dotfiles, scripts and Documents -> NAS
    copy: ~ (4 item(s)) -> server.local:/mnt/raid1/backup/macmini
```

## Install

You need `rclone` (with your remotes already set up through `rclone config`) and
[uv](https://docs.astral.sh/uv/). rbackup is a single Python script. uv reads the dependency
list at the top of the file and installs PyYAML on first run, so there's no virtualenv to
manage.

```bash
git clone <repo-url> ~/Repos/backup_tool
cd ~/Repos/backup_tool
./install.sh
```

`install.sh` is safe to run again. It:

1. Checks that rclone is installed.
2. Makes sure `uv` works. If it doesn't and mise is installed, the script sets mise's global uv,
   reusing a version mise already has before downloading the latest. Without mise, or if that
   fails, it stops and says what to install by hand.
3. Creates `config/config.yaml` from `config/config.example.yaml`, unless it already exists.
4. Links `~/.local/bin/rbackup` to the script in the repo.
5. Links `~/.config/rbackup` to the repo's `config/` folder, so edits to the config in the
   repo take effect immediately.
6. Runs `rbackup validate`.

On a fresh clone, edit `config/config.yaml` for that machine before your first run.

It never overwrites an existing file or folder. If `~/.config/rbackup` already exists, it stops
and tells you; `./install.sh --force` moves the existing one aside to
`~/.config/rbackup.bak-<timestamp>` first. Use `--skip-uv` if you install uv yourself. If
`~/.local/bin` isn't on your PATH, the script prints the line to add for fish or zsh.

Check that it works. `plan` prints the rclone commands without running anything:

```bash
rbackup validate
rbackup plan
```

## Usage

```
rbackup [-c CONFIG] list
rbackup [-c CONFIG] plan     [SET ...] [rclone flags]
rbackup [-c CONFIG] validate [SET ...]
rbackup [-c CONFIG] run      [SET ...] [rclone flags] [-- rclone flags]
```

| Command    | What it does |
|------------|--------------|
| `list`     | Lists the sets in the config |
| `plan`     | Prints the exact rclone commands that `run` would execute |
| `validate` | Checks the config, the filter files and that every local source exists |
| `run`      | Runs the backups, one rclone call per item and destination, then prints a summary |

- With no set names, rbackup uses every set except those with `enabled: false`. A set you name
  explicitly runs even if it's disabled.
- Flags rbackup doesn't know are passed to rclone, so `rbackup run --dry-run` works. Flags
  that take a value go after `--`: `rbackup run home -- --max-age 24h`.
- If one job fails, the rest still run. The exit code is `0` if all jobs succeeded, `1` if any
  failed and `2` for a config error.
- The config comes from `-c`, otherwise from `$RBACKUP_CONFIG`, otherwise from
  `~/.config/rbackup/config.yaml`.

```bash
rbackup run                          # everything
rbackup run photography --dry-run    # one set, show what would change
rbackup run home -- --max-age 24h -v # extra rclone flags
```

## The config file

Each machine has its own `config/config.yaml`, and git ignores it. The repo tracks
`config/config.example.yaml` as a starting point, plus the shared filter list
`config/filters.txt`. Because the config isn't in git, back it up yourself: add the repo's
`config/` folder to one of your sets, or keep a copy somewhere else.

```yaml
version: 1

defaults:            # every set inherits these
  mode: copy
  ...

sets:                # sets run in the order they're written
  <set-name>:
    source: ...
    dest: ...
    items: [...]
```

### How a set becomes rclone commands

Each **item** under a set becomes its own rclone call, once for every destination:

```
<source>/<item.path>   ->   <dest>/<item.dest>      (item.dest defaults to item.path)
```

So `source: "~"`, `dest: nas:/backup` and item `Documents` give
`rclone copy ~/Documents nas:/backup/Documents ...`.

- **Folders** use `rclone copy` or `rclone sync`, depending on `mode`.
- **Files** use `rclone copyto`, so `.aerospace.toml` ends up at `<dest>/.aerospace.toml`.
  Filters don't apply to files listed by name (rclone doesn't allow filters on a single-file
  transfer).
- **No `items`** means the whole source goes straight into the destination.
- Because each item is a separate call, `sync` can only delete inside that item's own
  destination folder, never anything next to it.

### Remote sources

`source` can be an rclone remote, for example to pull a cloud drive onto a local disk:

```yaml
sets:
  dropbox:
    source: "dropbox:"           # keep the quotes: trailing colon
    dest: /mnt/backup/dropbox
```

- `validate` doesn't check that a remote source exists. rclone reports it when the set runs.
- `items` must be relative paths to **folders**. rbackup can't tell a remote file from a
  folder, so use `excludes` or a filter file to pick out single files.

### `defaults`

| Key           | Default      | Meaning |
|---------------|--------------|---------|
| `mode`        | `copy`       | `copy` (never deletes on the destination) or `sync` (makes the destination match the source) |
| `date_format` | `%Y-%m-%d`   | [strftime](https://strftime.org) format used for `{date}` in `backup_dir` |
| `flags`       | `[]`         | rclone flags added to every command |
| `filter_file` | none         | rclone [filter file](https://rclone.org/filtering/) (`- pattern` / `+ pattern` lines) applied to every set |
| `excludes`    | `[]`         | Extra exclude patterns applied to every set |

### Set keys

| Key               | Meaning |
|-------------------|---------|
| `source`          | Local folder or rclone remote (`"dropbox:"`, `nas:/photos`) that item paths are relative to. Required. See [Remote sources](#remote-sources). Write a bare home folder as `"~"` with quotes, because YAML reads an unquoted `~` as empty. |
| `dest`            | One destination: an rclone remote path (`nas:/backup`, `crypt-photo:`) or a local path |
| `dests`           | Several destinations instead of `dest`. Each entry is either a string or `{remote, name, flags_extra}`, where `flags_extra` applies to that destination only |
| `items`           | List of files and folders under `source`. Each is a string or an item mapping (see below). Leave it out to back up the whole source |
| `mode`            | Overrides `defaults.mode` |
| `backup_dir`      | Keep files that a run overwrites or deletes, instead of losing them. See below |
| `filter_file`     | An extra filter file for this set, used **in addition to** the default one |
| `default_filters` | `false` turns off `defaults.filter_file` and `defaults.excludes` for this set |
| `excludes`        | Extra exclude patterns for this set |
| `flags`           | **Replaces** `defaults.flags` for this set |
| `flags_extra`     | **Adds** flags to the inherited ones |
| `enabled`         | `false` skips the set unless you name it on the command line |
| `description`     | Shown by `rbackup list` |

### Item keys

An item can be a plain string (`- Documents`) or a mapping:

| Key               | Meaning |
|-------------------|---------|
| `path`            | Path relative to `source`. An absolute path or a `~/...` path also works; its destination name is then its basename. Required |
| `dest`            | Name under the set's destination. Defaults to `path`; `.` means the destination itself |
| `mode`            | Overrides the set's mode for this item |
| `excludes`, `filter_file`, `default_filters`, `flags_extra` | Same as on the set, for this item only |

### How the levels combine

From least to most specific, the levels are defaults, set, destination and item.

- `mode` and `default_filters`: the most specific value wins.
- `flags`: a set's `flags` replaces the default flags. Every `flags_extra` (set, destination,
  item) is added on top.
- Filters add up. rclone uses the **first rule that matches**, so rbackup passes the most
  specific rules first: item excludes, set excludes, default excludes, then item filter file,
  set filter file, default filter file. A `- gcloud/**` on an item therefore wins over any
  `+` rule in the default file.

> **Filter patterns are relative to each item's folder**, because that folder is the root of
> its rclone call. Patterns without a leading `/` (like `node_modules/**`) match at any depth,
> so they work everywhere. A pattern that names a parent folder, like `.config/*/Cache/**`,
> only matches when the item is your home folder. For an item `.config`, write it as
> `*/Cache/**` in that item's `excludes`.

### `backup_dir`

This sets rclone's [`--backup-dir`](https://rclone.org/docs/#backup-dir-dir). Files that a run
would overwrite (with `copy` or `sync`) or delete (with `sync`) get moved there instead.

- `{date}` is replaced with today's date in `defaults.date_format`. `{set}` is replaced with the
  set's name.
- A **relative** path is placed inside each destination: `_deleted/{date}` with
  `dest: nas:/backup` becomes `nas:/backup/_deleted/2026-12-12`.
- An absolute path or remote path is used as given. It has to be on the same remote as the
  destination.
- rbackup adds the item's name, so items can't overwrite each other's saved files:
  `nas:/backup/_deleted/2026-12-12/Projects/...`.
- `validate` rejects a `backup_dir` that sits inside the destination it protects, because
  rclone would refuse it.

## Examples

**A few dotfiles and folders from your home folder:**

```yaml
version: 1
defaults:
  flags: [--links, --progress]
  filter_file: filters.txt
sets:
  home:
    source: "~"
    dest: nas:/backup/laptop
    items:
      - .zshrc
      - .ssh
      - Documents
      - path: .config
        excludes: ['gcloud/**', '*/Cache/**']
```

**Mirror a folder, keeping deleted and changed files for a while:**

```yaml
defaults:
  date_format: "%Y-%m-%d_%H%M"    # one backup folder per run, not per day
sets:
  projects:
    source: ~/Projects
    dest: nas:/backup/projects
    mode: sync
    backup_dir: nas:/backup/projects-deleted/{date}
```

**One source to two destinations, with an extra flag for one of them:**

```yaml
sets:
  photos:
    source: ~/Photography
    dests:
      - nas:/photos
      - name: cloud
        remote: "crypt-photo:"
        flags_extra: [--fast-list]
    flags: [--update]       # don't overwrite newer files on the destination
```

**Turn off the shared filter file for one set:**

```yaml
sets:
  raw-dump:
    source: /Volumes/Card
    dest: nas:/incoming
    default_filters: false
    excludes: ['.Trashes/**']
```

## Filter file

`config/filters.txt` is a full rclone filter list. It skips version-control folders, package
caches, virtualenvs, build tools, browser profiles, container images and OS clutter. Notes:

- Lines start with `- ` (exclude) or `+ ` (include), and the first match wins. Put any
  re-includes (`+ ...`) above the excludes they override.
- It excludes `.git/**`. A local-only repo then loses its history in the backup (the working
  files are still copied). Comment that line out if you need it.
- Add `--exclude-if-present CACHEDIR.TAG` to `flags` to also skip any folder that a tool has
  marked as a cache.
- To see what a filter file compiles to:
  `rclone lsf ~ --filter-from config/filters.txt --dump filters`

## Running it on a schedule

`rbackup run` doesn't need a terminal. For a nightly run on macOS, add a launchd agent or a
cron line that calls the full path, and log the output:

```cron
0 2 * * * $HOME/.local/bin/rbackup run -- --progress=false >> $HOME/.local/state/rbackup.log 2>&1
```

Cron's PATH is minimal, so set a `PATH=` line at the top of the crontab that includes the
folders holding `uv` and `rclone`. `dirname "$(command -v uv)"` shows where uv is.
