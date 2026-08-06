# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this repo is

Packaging, not application code. It wraps the vendor RPM
`bin/pstcli-4.3.0.0.1661.x86_64.release.rpm` (Dell PowerStore CLI) into a Rocky
Linux 9 container so it can be run from a host that cannot execute it natively.
There is no source code, no test suite, and no build system beyond `docker build`.

## Commands

```bash
docker build --platform linux/amd64 -t pstcli:4.3.0.0.1661 .   # build
docker compose build                                            # same, via compose

./pstcli -version                                               # smoke test
./pstcli -d <array-ip> -u <user> -ssl store cluster show        # one-shot command
./pstcli -d <array-ip> -u <user> -session                       # interactive session
docker compose run --rm pstcli -version                         # compose equivalent
```

`./pstcli -version` is the verification step after any change to the Dockerfile
or the RPM. There is nothing else to run.

## Constraints that break the build if violated

- **Every build and run needs `--platform linux/amd64`.** The RPM installs a
  native x86_64 binary (`/opt/dellemc/pstcli-<version>/pstcli.x`, symlinked to
  `/usr/bin/pstcli`). It is not Java. On the arm64 dev Mac it only runs emulated;
  losing the platform pin produces `exec format error`.
- **`libxcrypt-compat` must stay in the Dockerfile's install list.** The RPM
  declares no dependency beyond `/bin/sh`, but the binary links `libcrypt.so.1`,
  which stock Rocky 9 does not ship. Removing it yields
  `error while loading shared libraries: libcrypt.so.1`.
- **`--nogpgcheck` is required.** The RPM carries a Dell signature whose key is
  not in the base image.

## How the pieces relate

Three entrypoints wrap the same image. `.env` (from `.env.example`) is the
single place to set `PSTCLI_RPM` / `PSTCLI_IMAGE`; compose substitutes them and
the wrapper sources them. The values hardcoded in `Dockerfile`,
`docker-compose.yml`, and `pstcli` are only the no-`.env` fallbacks, so an
upgrade still touches all of them plus `.env.example`.

Config precedence in the wrapper, highest first: explicit command-line flag >
variable already exported in the shell > `.env`. The `.env` loader skips any
name already set, which is what makes the middle rule hold; a plain
`set -a; . .env` would invert it.

`PSTORE_HOST` / `PSTORE_USER` / `PSTORE_SSL` are a wrapper-only convenience —
`pstcli` itself reads no environment variables, so they do nothing under raw
`docker run` or `docker compose run`.

All three mount `./state` at `/root` and the working directory at `/work`. The
`state/` mount is load-bearing: `pstcli` keeps saved credentials and trusted TLS
certificates in `$HOME`, so without it every invocation re-prompts for the
certificate and forgets stored credentials. `state/` therefore holds secrets and
is excluded by both `.dockerignore` and `.gitignore` — keep it that way.

The vendor RPM in `bin/` is tracked (4.7 MB): it is the sole input to the image,
so the build is not reproducible without it. It is proprietary Dell software in
a public repo — MIT in `LICENSE` covers the packaging only, and `NOTICE` carves
`bin/` out. Keep that carve-out intact when editing either file, and update
`NOTICE` if the RPM version changes.

The `pstcli` wrapper adds one behaviour the other two lack: it passes `-it` only
when stdin and stdout are both terminals, so it works inside pipes and scripts.
Compose sets `tty: true` unconditionally and will fail in a non-TTY context.

`pstcli` is a one-shot command, not a service, so the compose service is gated
behind a `cli` profile: a bare `docker compose up` reports `no service selected`
instead of running the CLI with no arguments. `run` enables the profile
implicitly; `build` does not, hence `docker compose --profile cli build`.

## TLS and credentials

`-ssl` selects certificate handling: `interactive` (default, prompts),
`store` (accept and persist to `state/`), `reject` (fail on untrusted),
`accept` (accept anything, every call, no trust-on-first-use — lab only).
Prefer `store` on a verified first connect, then `reject` for automation.

For unattended use, `./pstcli -d <array> -u <user> -save_cred` once, then omit
credentials on later calls — rather than `-p <password>`, which lands in shell
history and the process list.

## Vendor help is authoritative

Do not guess `pstcli` object/action syntax. `./pstcli -help` lists client
options, `./pstcli help CMD` gives detailed option help, and the full object
reference is served by the array itself and only available once connected:
`./pstcli -d <array> -u <user> help`.
