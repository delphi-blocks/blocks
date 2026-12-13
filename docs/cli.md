# Command-line reference

This page lists every Blocks command and its options. The text below is the output of `blocks help` and `blocks help <command>`.

Run `blocks help <command>` at any time to get the same information from the command line.

## Overview

Delphi package manager: download, compile and register packages from a GitHub-hosted repository into your Delphi/RAD Studio installation.

```
Usage: Blocks <command> [options]

Commands:
  install <package>      Install a package by id (vendor.name) or name.
  build <package>        Recompile an already-installed package without downloading it.
  update <package>       Update an installed package and recompile its dependents.
  uninstall <package>    Remove a package from the workspace and database.
  run                    Open the Delphi IDE bound to the current workspace.
  init                   Initialise the workspace and download the package repository.
  list                   List packages installed in the current workspace.
  product [name...]      Show Delphi installations. Pass names to filter and get details.
  search [pattern]       Search the repository index by id, name, description or keywords.
  config                 Read or write workspace or system configuration values.
  view <id[@version]>    Show details of a package from the repository.
  validate <file>        Check a package manifest file for errors.
  version                Print the version of the blocks executable.
  upgrade                Check for a newer release and download the setup if available.
  help [command]         Show this message, or detailed help for a specific command.

Examples:
  Blocks init /product delphi13
  Blocks install owner.package
  Blocks install package /silent
  Blocks uninstall owner.package
  Blocks search json
  Blocks list
  Blocks help install
```

## Common commands

```bat
REM Initialise the workspace in the current directory (prompts for Delphi version)
blocks init

REM Install a package (latest, or a specific version)
blocks install owner.package
blocks install owner.package@1.2.0

REM Update a package (proposes the latest within the installed major, or pick one)
blocks update owner.package
blocks update owner.package@2.0.0

REM Uninstall a package
blocks uninstall owner.package

REM List installed packages
blocks list

REM Show detected Delphi installations and the workspace bound to each registry profile
blocks product

REM Show all properties for each installation (active platforms, search paths, running status)
blocks product /detail

REM Show details for a specific version (optionally with a registry profile)
blocks product delphi13
blocks product delphi13:blocks

REM Show details for multiple versions at once
blocks product delphi12 delphi13

REM View package info
blocks view owner.package@1.2.0
blocks view owner.package /versions

REM Check a manifest before publishing it
blocks validate owner.package.manifest.json

REM Manage repository sources
blocks config sources
blocks config /add sources=https://github.com/owner/my-repo
```

## Install

Downloads, compiles and registers a Delphi package into the active
Delphi installation. The package can be specified by id (`vendor.name`)
or by name; ambiguous names prompt for selection.

```
Usage: Blocks install <package> [options]

Arguments:
  <package>              Package id (vendor.name) or package name.
                         Append @<constraint> to specify a version constraint (e.g. owner.pkg@1.2.0,
                         owner.pkg@^1.2.0, owner.pkg@>=1.0.0).

Options:
  /overwrite             Overwrite the project directory if it already exists.
  /silent                Skip non-critical interactive prompts (use defaults).
  /force                 Skip dependencies that conflict with the requested constraint
                         instead of raising an error, using the already-installed version.

Examples:
  Blocks install owner.package
  Blocks install owner.package@1.2.0
  Blocks install owner.package@^1.2.0 /force
  Blocks install package /silent
```

## Build

Recompiles and re-registers a package that is already installed, reusing the
sources already present in the workspace (no download). The package must have
been installed first with `blocks install`.

```
Usage: Blocks build <package> [options]

Arguments:
  <package>              Package id (vendor.name) or package name.

Options:
  /silent                Skip non-critical interactive prompts (use defaults).

Examples:
  Blocks build owner.package
  Blocks build package /silent
```

## Update

Updates an already-installed package to a newer version and recompiles the
packages that depend on it — directly **and transitively** (in Delphi their DCUs
are tied to the version they were compiled against). With no version it proposes
the highest release within the installed major version (interactively, unless
`/silent`); append `@<version>` to target a specific one — a downgrade is allowed
too.

Before updating, two compatibility checks run and report **all** problems found:

- **Downward** — the new version's dependencies against what is installed. A
  missing dependency is fine (it will be installed); a present-but-incompatible one
  is a problem.
- **Upward** — the installed packages that depend on this one, against the new
  version's number.

If any problem is found the update is **refused** and the workspace is left
untouched: uninstall or update the conflicting packages listed first, then retry.
This guarantees the workspace never ends up in an invalid state.

Once the checks pass, the currently installed version is **uninstalled first**
(so version-suffixed artifacts, the IDE design-time registration and the DCU
folder of the old version are not left behind), then the new version is installed
and every dependent is recompiled in dependency order.

```
Usage: Blocks update <package> [options]

Arguments:
  <package>              Package id (vendor.name) or package name.
                         Append @<version> to target a specific version.

Options:
  /silent                Skip the version prompt, taking the proposed version.

Examples:
  Blocks update owner.package
  Blocks update owner.package@2.0.0
```

## Uninstall

Removes a previously installed package: deletes its project directory
and the corresponding entry from the local database.

```
Usage: Blocks uninstall <package> [options]

Arguments:
  <package>              Package id (vendor.name) or package name.

Example:
  Blocks uninstall owner.package
```

## Run

Opens the Delphi IDE bound to the current workspace. The executable is read from
the registry profile configured for the workspace
(`HKCU\Software\Embarcadero\<registrykey>\<bdsversion>`, value `App`, or `App64`
when `idearchitecture=Win64`). When the registry profile is not the default
`BDS`, the IDE is started with `-r <registrykey>`; `idepersonality` adds
`-p <personality>` and `idehighdpi` adds `-highdpi:<value>`.

When no Delphi is configured (outside a workspace) and none is given on the
command line, you are prompted to choose from the installed versions, like
`init`. The target can also be given as a bare `<version>` (or
`<version>:<regkey>`), or via `product=<version>`. A registry profile that does
not exist yet is created by Delphi on first launch (a warning is printed).

```
Usage: Blocks run [<version>[:<regkey>] | key=value ...]

Arguments (override the workspace config for this launch only):
  <version>[:<regkey>]   Target Delphi as a bare token, e.g. delphi13 or
                         delphi13:myprofile. Shorthand for product=<version>.
                         If omitted, you are prompted to choose.
  product=<version>      Same as the bare form (use product=<version>:<regkey>
                         to also set the profile).
  idearchitecture=<v>    Which IDE to launch: default, Win32 or Win64. Win64 uses the
                         64-bit IDE (App64) when available, else falls back to 32-bit.
  idepersonality=<v>     IDE personality (bds.exe -p): default, Delphi or CBuilder.
  idehighdpi=<v>         HighDPI override (bds.exe -highdpi:): default, unaware,
                         systemaware, permonitor, permonitorv2 or unawaregdiscaling.

Examples:
  Blocks run
  Blocks run idearchitecture=Win64
  Blocks run idehighdpi=permonitorv2 idepersonality=Delphi
  Blocks run delphi13
  Blocks run delphi13:myprofile
  Blocks run delphi13 idehighdpi=permonitorv2
```

The `idearchitecture`, `idepersonality` and `idehighdpi` keys can be persisted in
the workspace with [`config`](config.md#idearchitecture-idepersonality-and-idehighdpi);
passing them on the `run` command line overrides the stored value for that launch only.

## Init

Creates the `.blocks\` directory in the current folder, selects the target
Delphi version, and downloads the remote package repository.
Run this once per workspace before using install.

```
Usage: Blocks init [<version>[:<regkey>]] [options]

Arguments:
  <version>[:<regkey>]   Target Delphi version (e.g. delphi12, delphi13), optionally
                         followed by the registry profile key used with bds.exe -r <key>
                         (default: BDS), e.g. delphi13:myprofile.
                         If omitted, you will be prompted to choose.
                         Run "Blocks product" to see valid values.
                         The profile must already exist: if it does not, run
                         "Blocks run <version>:<regkey>" first to let Delphi create it.

Options:
  /product <spec>        Same as the bare <version>[:<regkey>] argument.
  /source <url>          Package source(s) to use instead of the default.
  /sources <url>         Alias of /source. Separate multiple sources with commas.
  /platforms <list>      Comma-separated platforms to target (e.g. Win32,Win64).
                         If omitted, you will be prompted to choose; selecting
                         none targets all platforms supported by the version.

Examples:
  Blocks init
  Blocks init /source https://github.com/owner/repo
  Blocks init /sources https://github.com/a/r1,https://github.com/b/r2
  Blocks init /product delphi13 /platforms Win32,Win64
  Blocks init delphi13:myprofile
```

When the workspace is already initialised, `init` only refreshes the repository:
a Delphi version argument is ignored (with a warning); use
[`config`](config.md) to change it.

### One workspace per Delphi profile

A Delphi registry profile (a version plus a registry key, e.g. `delphi13:BDS`) has
a single library path and PATH, so it must be used by one workspace only.
`init` records the workspace as the owner of its profile under
`HKCU\Software\Blocks\Workspaces` (value name `delphi13:BDS`, value data the
workspace directory). The check also runs on every command that needs a
workspace, so existing workspaces are registered the first time they are used.

When the profile is already owned by **another existing workspace**, blocks asks
what to do:

1. **Cancel** the operation (the default, also when no answer is given).
2. **Replace** the owner with the current directory. If the other workspace still
   has installed packages they are listed and a confirmation is required: their
   library paths stay registered in the IDE and may conflict with this workspace,
   so uninstalling them first is safer.
3. **Move** to the owner workspace and continue the command there.
4. **Ignore** the conflict and continue (not recommended).

An owner directory that is no longer a workspace (deleted or moved) is replaced
silently.

## List

Lists all packages installed in the current workspace. The Delphi version is read from the workspace configuration (set during init).

```
Usage: Blocks list

Example:
  Blocks list
```

## Product

Shows Delphi/RAD Studio installations detected in the Windows registry. Use the version name shown here as the `/product` argument for other commands.

```
Usage: Blocks product [name[:regkey]...] [options]

Options:
  /all                   Show all supported Delphi versions instead of installed ones.
  /detail                Show all properties for each installed product.

Examples:
  Blocks product
  Blocks product /all
  Blocks product /detail
  Blocks product delphi12
  Blocks product delphi12:blocks
  Blocks product delphi12 delphi13
```

The **running status** checks the actual `bds.exe` command line: a profile opened with `bds.exe -r blocks` is only shown as running for the `blocks` registry key, not for `BDS` or any other profile.

With `/detail` (or when filtering by name), only **active platforms** are listed — those for which a platform SDK is configured (`Win32` and `Win64` are always active; others require a matching SDK entry under `PlatformSDKs` in the registry).

## Search

Searches the local repository index by id, name, description and keywords. The match is case insensitive and looks for any substring.

```
Usage: Blocks search [pattern]

Arguments:
  [pattern]              Substring to look for; omit to list all packages.

Examples:
  Blocks search json
  Blocks search
```

## Config

Reads or writes workspace or system configuration values. See
[Configuration](config.md) for a detailed description of every key.

```
Usage: Blocks config [/add | /delete] [/system] [<key>[=<value>] ...]

Arguments:
  <key>                  Print the current value of the given key.
  <key>=<value>          Set the key to the given value.

Options:
  /add                   Append the value instead of replacing it (for list keys).
  /delete                Remove the value from a list key (for list keys).
  /system                Read or write system-level config (Windows registry) instead of
                         workspace config.

Workspace keys:
  sources                Comma-separated list of repository URLs used by "init".
                         After changing this key, run "Blocks init" to refresh
                         the local repository.
  platforms              Comma-separated platforms this workspace targets (e.g.
                         Win32,Win64). Empty means all platforms supported by the
                         Delphi version. Supports /add and /delete.
  product                Target Delphi version name (e.g. delphi12, delphi13).
  registrykey            Registry profile key for the target Delphi IDE (default: BDS).
  updatedcpsearchpath    When true, "init" adds the blocks DCP output directory to the
                         Delphi library Search Path (true/false, default: false).
                         After changing this key, run "Blocks init" to apply.
  toolarchitecture       Compiler tools architecture MSBuild uses (Delphi 13+):
                         default (don't pass the flag), x32 (32-bit tools) or
                         x64 (64-bit tools, more memory). Default: default.
                         Does not change the produced binary.
  idearchitecture        IDE "run" launches: default, Win32 or Win64 (Delphi 13+).
                         Win64 uses the 64-bit IDE when available. Default: default.
  idepersonality         IDE personality "run" selects (bds.exe -p):
                         default, Delphi or CBuilder. Default: default.
  idehighdpi             HighDPI override "run" applies (bds.exe -highdpi:):
                         default, unaware, systemaware, permonitor, permonitorv2
                         or unawaregdiscaling. Default: default.

System keys:
  InstallPath            Specifies the directory containing the blocks.exe to launch
                         when multiple installations are present. This key is only
                         available when Blocks was installed using the setup package
                         and requires the launcher to function.
  GitPath                Full path to git.exe, used to fetch "git" repositories.
                         When unset, git is taken from the PATH.

Examples:
  Blocks config
  Blocks config sources
  Blocks config sources=https://github.com/owner/my-repo
  Blocks config /add sources=https://github.com/owner/other-repo
  Blocks config /delete sources=https://github.com/owner/other-repo
  Blocks config product
  Blocks config platforms=Win32,Win64
  Blocks config /add platforms=Win64
  Blocks config /delete platforms=Win64
  Blocks config registrykey=myprofile
  Blocks config updatedcpsearchpath=true
  Blocks config toolarchitecture=x64
  Blocks config idearchitecture=Win64
  Blocks config idehighdpi=permonitorv2
  Blocks config /system InstallPath
  Blocks config /system InstallPath=C:\Tools\Blocks
  Blocks config /system GitPath=C:\Program Files\Git\bin\git.exe
```

## View

Shows details of a package from the local repository.

```
Usage: Blocks view <id[@version]> [options]

Arguments:
  <id[@version]>         Package id; optional @version selects a specific version
                         (latest is used when omitted, e.g. owner.package or owner.package@1.2.0).

Options:
  /raw                   Print the raw manifest JSON instead of the formatted summary.
  /versions              List all available versions of the package.

Examples:
  Blocks view owner.package
  Blocks view owner.package@1.2.0
  Blocks view owner.package@1.2.0 /raw
  Blocks view owner.package /versions
```

## Validate

Checks a package manifest file for errors before publishing it to the repository.
It does not need a workspace.

```
Usage: Blocks validate <file>

Arguments:
  <file>                 Path of the manifest JSON file (e.g. owner.package.manifest.json).

Example:
  Blocks validate owner.package.manifest.json
```

Every problem is reported at once, as an **error** or a **warning**, prefixed by the
JSON path of the offending node (e.g. `packages[0].type`). The exit code is `1` when
the manifest has at least one error; warnings alone keep it at `0`.

Errors:

- A mandatory field is missing or empty: `$schema`, `id`, `name`, `version`, and —
  unless the manifest is a [meta-package](manifest.md#meta-packages) — `platforms`
  (at least one platform) and `packages` (at least one package).
- `$schema` is not a supported schema. Currently only
  `https://delphi-blocks.dev/schema/package.v1.json` is accepted.
- `id` is not in `vendor.name` form: it must contain at least one dot, and every
  dot-separated part must be a valid Windows file name (no `< > : " / \ | ? *`, no
  control characters, no empty part, no trailing space, no reserved device names
  such as `CON` or `NUL`). The name may contain further dots (`GDK.Markdown4D.Core`):
  the id is split on its first dot.
- `name` is not a valid file name (dots are allowed, but not as the last character).
- `version` is not `MAJOR.MINOR.PATCH` (an optional fourth build number is allowed).
- `repository.type` is not one of `github`, `bitbucket`, `git`, `svn`, `local`, `none`.
- `repository.url` is missing (for any type but `none`) or invalid: an `http(s)` URL
  for `github`/`bitbucket`; an `http(s)`, `ssh`, `git`, `file` URL or the
  `user@host:path` form for `git`; an `http(s)`, `svn`, `svn+ssh` or `file` URL for
  `svn`; a path without invalid characters for `local`.
- A `git` repository sets more than one of `tag`, `commit`, `branch`.
- A `packages[]` entry has no `name`, or its `type` does not contain `runtime`
  and/or `designtime`.
- A `packageOptions.folders` key or a `packages[].products` entry is not a supported
  Delphi version (`delphixe6` … `delphi13`, optionally followed by `+`).
- A `dependencies` key is not a valid `vendor.name` id.
- A field has the wrong JSON type (e.g. `keywords` not an array of strings,
  `runtimeOnly` not a boolean), `homepage` is not an `http(s)` URL, or the file is
  not valid JSON.

Warnings:

- `packages[].type` contains a value other than `runtime`/`designtime` (e.g. `FMX`):
  it is allowed but ignored by Blocks.
- The `repository` node is missing: the manifest is treated as a meta-package.
- A meta-package declares no `dependencies`.
- The file name does not match the id (`<id>.manifest.json`).

## Version

Prints the version number of the blocks executable.

```
Usage: Blocks version

Options:
  /silent                Show only the version number.

Example:
  Blocks version
  Blocks version /silent
```

## Upgrade

Checks GitHub for a newer release of blocks and, if one is found,
downloads and launches the setup package.

```
Usage: Blocks upgrade [options]

Options:
  /check                 Only check whether a newer version is available; do not download.
  /force                 Download and install even if the current version is already up to date.

Examples:
  Blocks upgrade
  Blocks upgrade /check
  Blocks upgrade /force
```

## Help

`blocks help` prints the [Overview](#overview) shown at the top of this page. Pass a command name to get the detailed help for that command, e.g. `blocks help install`.
