# Changelog

All notable changes to this project are documented here. Format based on
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/); this project
follows [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.3.0] - 2026-11-03

### Changed

- **Breaking:** requires Zig 0.17.0 (`minimum_zig_version`). On Zig 0.16,
  stay on 0.2.x:
  `zig fetch --save https://github.com/sakakibara/env-zig/archive/refs/tags/v0.2.1.tar.gz`.
  0.2.x takes fixes on the `zig-0.16` branch; the README's Compatibility
  section gives the dates.

## [0.2.1] - 2026-07-31

### Fixed

- `dirs.expandTildeIn` no longer declares `NoHomeDir`, which it cannot return:
  the home arrives from the caller, so allocation is its only failure. The
  shared `Error` alias made the signature claim otherwise, forcing a caller
  that already holds a home to handle an error it can never receive.

## [0.2.0] - 2026-07-31

### Added

- `dirs.expandTildeIn`: expand a leading `~` against a home the caller already
  holds, the counterpart to `baseDirIn`. A program that keeps its own answer
  for "no home in the environment" no longer has a second one derived behind
  its back by `expandTilde`.

### Fixed

- `~\x` expands on Windows. `expandTilde` matched only `~` and `~/`, so the
  spelling a PowerShell user actually types was left alone -- on the one
  platform where in-process expansion is the only thing that makes `~` work at
  all, since PowerShell passes it to a native program verbatim. What separates
  is now the platform's own rule (`std.fs.path.isSep`): `/` everywhere, `\`
  additionally on Windows. On POSIX a backslash stays an ordinary filename
  byte, so `~\x` still names the relative path it always did.

## [0.1.2] - 2026-07-27

### Fixed

- A POSIX-form `HOME` on Windows (`/c/Users/me`, as Git Bash or MSYS2 export
  it) is now rejected in favour of `USERPROFILE`: it names no stable location,
  resolving against whatever drive happens to be current. Home resolution on
  Windows now requires a drive letter or a UNC/device path; non-Windows
  resolution is unchanged.

## [0.1.1] - 2026-07-13

### Fixed

- A relative `XDG_*` base is invalid per the XDG spec and is now ignored rather
  than returned, since it would resolve against whatever directory the process
  happened to be sitting in. Absoluteness is judged by the OS the resolution is
  pinned to, not the host's: `C:\x` is absolute on Windows and nowhere else.

## [0.1.0] - 2026-07-13

### Added

- `Env`: the process environment as a union of the real one or a supplied map,
  so a program takes its environment as an argument and a test hands it one.
  Windows resolves `std.process.Environ.Block` to a `GlobalBlock` -- the
  environment lives in the PEB, which moves when edited, so no pointer to a
  synthetic one can exist -- and a test there is otherwise left mutating the
  environment of the process running it.
- `dirs`: `home`, `username`, `hostname`, and the XDG base directories, each
  derived from an `Env`. XDG is honoured on every platform; absent it, POSIX
  nests under `~/.config` and `~/.local` and Windows under `%LOCALAPPDATA%`.
  `hostname` reads `COMPUTERNAME` on Windows, where `std.posix.gethostname`
  does not exist. `expandTilde`/`contractTilde` for `~`.
- `configHomeFor` and its siblings resolve against a named OS rather than the
  host's, so a program can pin every platform's answer from whichever one runs
  its tests. `baseDirIn` takes a home already in hand, for a program that keeps
  its own answer for an environment naming none.
- `path`: `joinRel`, `joinSegments`, `toRel`, `relUnder`, keeping a
  `/`-delimited relative path (as config and repositories write it) apart from
  a native filesystem path, which `std.fs.path.join` does not distinguish.

[Unreleased]: https://github.com/sakakibara/env-zig/compare/v0.3.0...HEAD
[0.3.0]: https://github.com/sakakibara/env-zig/compare/v0.2.1...v0.3.0
[0.2.1]: https://github.com/sakakibara/env-zig/compare/v0.2.0...v0.2.1
[0.2.0]: https://github.com/sakakibara/env-zig/compare/v0.1.2...v0.2.0
[0.1.2]: https://github.com/sakakibara/env-zig/compare/v0.1.1...v0.1.2
[0.1.1]: https://github.com/sakakibara/env-zig/compare/v0.1.0...v0.1.1
[0.1.0]: https://github.com/sakakibara/env-zig/releases/tag/v0.1.0
