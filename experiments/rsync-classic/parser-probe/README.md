# Parsing-only compiled probe

Archived evidence only: classic rsync support is NO-GO by maintainer decision.
See the [recorded decision](../../../docs/research/rsync-classic-over-ssh.md).
Do not treat this probe or its reproduction instructions as an active
development plan or an approved dispatcher.

This program has no command execution path. It observes one restricted POSIX
command AST using `mvdan.cc/sh/v3/syntax` v3.14.1 (BSD-3-Clause). It imports
neither the upstream interpreter nor `os/exec`. It bounds input size, rejects
assignments, redirections, active expansions and compound commands, and emits
printed shell words. Those strings retain quoting: **they are not decoded
argv**.

It does not validate rsync option semantics, parse the rsync wire protocol,
expand wildcards or enforce a filesystem boundary. For example, `-s` passes this
syntax probe but is not authorized for execution. Never use this as a forced
dispatcher.

From this directory, with an existing Go toolchain:

```sh
go test -cover ./...
go test -fuzz FuzzInspect -fuzztime=30s -parallel=2
CGO_ENABLED=0 GOOS=linux GOARCH=arm64 go build -trimpath -ldflags='-s -w' -o /tmp/classic-parser-arm64 .
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -ldflags='-s -w' -o /tmp/classic-parser-amd64 .
```

Alternatively build `Dockerfile.parser` from the experiment directory to confine
the compiler to a build stage. The final image contains only Alpine and the
probe, and runs as UID/GID 10001. A short fuzz run is a crash check, not a
security audit.

The dependency requires Go 1.26 or newer. Tests here ran with the existing macOS
Go 1.27.5 toolchain. Host compilation and native Docker ARM64 execution are
distinct from the separately recorded emulated AMD64 execution.

The project's own probe source is covered by the repository MIT license. Binary
redistribution must also preserve the parser's BSD-3-Clause notices and the
applicable Go runtime notices. No dependency source or compiled executable is
vendored in this repository. Module versions and checksums are retained.
