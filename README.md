# pstcli in a container

[![Publish container image](https://github.com/fjacquet/pstore-cli/actions/workflows/publish.yml/badge.svg)](https://github.com/fjacquet/pstore-cli/actions/workflows/publish.yml)
[![GHCR](https://img.shields.io/badge/ghcr.io-pstore--cli-blue?logo=github)](https://github.com/fjacquet/pstore-cli/pkgs/container/pstore-cli)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

Dell PowerStore CLI (`pstcli` 4.3.0.0.1661) packaged in a Rocky Linux 9 container,
so it runs on any host with Docker — including Apple Silicon Macs.

## Why a container

The RPM ships an x86_64 native binary (`/opt/dellemc/pstcli-<version>/pstcli.x`,
symlinked to `/usr/bin/pstcli`). It is not Java. Two consequences:

- It cannot run on macOS at all, native or otherwise.
- On arm64 hosts it runs through emulation, so the image is pinned to
  `linux/amd64` everywhere (Dockerfile builds, compose, wrapper script).

The only runtime dependency missing from a stock Rocky 9 image is
`libcrypt.so.1`, provided by `libxcrypt-compat`. The RPM's own `Requires` list
declares nothing but `/bin/sh`, so that dependency is installed explicitly.

## Layout

| Path | Purpose |
|---|---|
| `bin/pstcli-4.3.0.0.1661.x86_64.release.rpm` | Vendor RPM (source of the install) |
| `Dockerfile` | Rocky 9 image with the RPM installed |
| `docker-compose.yml` | Compose service wrapping the same image |
| `pstcli` | Host wrapper script — the easiest entrypoint |
| `.env.example` | Template for local config; copy to `.env` (gitignored) |
| `state/` | Persisted container `$HOME`: saved creds + trusted certs |

## Configuration

```bash
cp .env.example .env
```

`.env` sets the RPM filename and image tag (read by both compose and the
wrapper), plus optional `PSTORE_HOST` / `PSTORE_USER` / `PSTORE_SSL` defaults so
you can stop retyping `-d` and `-u`. It is gitignored; `.env.example` is the
tracked template.

Precedence, highest first: an explicit flag on the command line, then a variable
already exported in your shell, then `.env`. So `./pstcli -d other-array ...`
overrides `PSTORE_HOST` for that one call.

Only the wrapper applies the `PSTORE_*` defaults — `pstcli` itself reads no
environment variables, so raw `docker run` and `docker compose run` still need
the flags spelled out.

There is deliberately no password variable. Use `-save_cred` (see below).

## Build

```bash
docker build --platform linux/amd64 -t pstcli:4.3.0.0.1661 .
# or
docker compose --profile cli build
```

The `--profile cli` flag is needed for compose builds: the service is
profile-gated so that a bare `docker compose up` cannot start it (see below).

The RPM is signed with a Dell key that is not in the base image, so it is
installed with `--nogpgcheck`. Verify the RPM's signature yourself if you need
provenance guarantees before trusting the build.

## Run

Three equivalent entrypoints. Pick one.

### Wrapper script (recommended)

```bash
./pstcli -version
./pstcli -d 10.0.0.10 -u admin -ssl store cluster show
./pstcli -d 10.0.0.10 -u admin -session      # interactive session
```

The script mounts `./state` at `/root` and the current directory at `/work`, and
only passes `-it` when stdin and stdout are both terminals — so it works
unchanged inside pipes and scripts.

Overrides:

```bash
PSTCLI_IMAGE=pstcli:dev ./pstcli -version    # different image tag
PSTCLI_STATE=~/.pstcli ./pstcli -version     # different state dir
```

### Compose

```bash
docker compose run --rm pstcli -version
docker compose run --rm pstcli -d 10.0.0.10 -u admin cluster show
```

`pstcli` is a one-shot command, not a long-running service, so `docker compose
up` would only run it with no arguments — printing usage and exiting. The
service sits behind a `cli` profile to prevent that: a bare `up` reports
`no service selected` and does nothing. `run` enables the profile automatically;
only `build` needs `--profile cli` spelled out.

### Plain docker

```bash
docker run --rm -it --platform linux/amd64 \
  -v "$PWD/state:/root" -v "$PWD:/work" -w /work \
  pstcli:4.3.0.0.1661 -d 10.0.0.10 -u admin cluster show
```

## Credentials and TLS

Both are stored under the container's `$HOME`, which is the `state/` directory
on the host. That is why it is mounted — without it, every invocation would
re-prompt for the certificate and forget saved credentials.

`state/` holds secrets. It is excluded from the image build via `.dockerignore`
and from version control via `.gitignore`; keep it off shared machines too.

TLS handling is chosen with `-ssl`:

| Mode | Behaviour |
|---|---|
| `interactive` | Prompt on an unknown certificate (default) |
| `store` | Trust and persist the certificate into `state/` |
| `accept` | Accept without storing — no trust-on-first-use protection |
| `reject` | Fail on any untrusted certificate |

Prefer `store` for a first connection you have verified, and `reject` for
automation against arrays whose certs are already in `state/`. Avoid `accept`
outside throwaway lab work: it accepts any certificate on every call, so it
gives no protection against a man-in-the-middle.

For unattended use, save credentials once rather than putting a password on the
command line, where it lands in your shell history and in the process list:

```bash
./pstcli -d 10.0.0.10 -u admin -save_cred
./pstcli -d 10.0.0.10 cluster show      # reuses the stored credential
```

## Built-in help

```bash
./pstcli -help                 # client options
./pstcli help CMD              # detailed command help
./pstcli -d <array> -u <user> help    # full object/action help from the array
```

The command reference is served by the array itself, so the full object list is
only available once connected.

## Upgrading the CLI

1. Drop the new RPM into `bin/`.
2. Bump `PSTCLI_VERSION`, `PSTCLI_RPM`, and `PSTCLI_IMAGE` in `.env` (and in
   `.env.example`, so the tracked template stays current).
3. Update the fallback defaults baked into `Dockerfile`, `docker-compose.yml`,
   and `pstcli` — they are what applies when no `.env` exists.
4. Rebuild and check `./pstcli -version`.

## Troubleshooting

**`cannot attach stdin to a TTY-enabled container`** — a TTY was requested where
none exists. The wrapper handles this; with raw `docker run` or compose, drop
`-it` / set `tty: false` in non-interactive contexts.

**`error while loading shared libraries: libcrypt.so.1`** — `libxcrypt-compat` is
missing from the image. It is installed by the Dockerfile; this only appears if
that line was removed.

**`exec format error`** — the platform pin was lost. Every build and run needs
`--platform linux/amd64`.

**Slow startup on Apple Silicon** — expected. The binary is emulated.

## License

The packaging in this repository — Dockerfile, compose file, wrapper script,
config templates, docs — is MIT licensed. See [LICENSE](LICENSE).

The vendor RPM under `bin/` is Dell PowerStore CLI, proprietary software owned
by Dell Inc. It is vendored unmodified so the build is reproducible, is not
covered by the MIT license, and carries no grant of rights from this project.
See [NOTICE](NOTICE). You can supply your own copy from Dell Support instead:
drop it in `bin/`, set `PSTCLI_RPM` in `.env`, rebuild.

Not affiliated with or endorsed by Dell Inc.
