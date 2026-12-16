# Archived classic-rsync exploration

Status: **closed, NO-GO** by maintainer decision on 2026-12-16. Classic rsync
over SSH will not be added: no evaluated solution demonstrated sufficient
security, compatibility and performance within the project constraints.

The canonical decision and historical findings are in
[the research report](../../docs/research/rsync-classic-over-ssh.md), with the
policy also recorded in [the roadmap](../../ROADMAP.md). Do not resume work
without an explicit maintainer decision to reopen the topic.

The rrsync/Python prototypes, build recipes and dependent live-test drivers have
been removed. They were never production dependencies. Historical result JSON,
package metadata and image identifiers are retained as evidence; their
references to removed files do not describe an available prototype or a
supported feature.

The independent `capture.sh` records client transport arguments without
connecting or executing them. The retained
[compiled parser probe](parser-probe/README.md) only analyzes syntax and prints
observations. It has no execution path and is not an approved dispatcher. Its
test and fuzz results do not authorize deployment.

Production still supports SFTP, modern SCP and rsync daemon over SSH only. No
production implementation, configuration, version, commit, tag or publication is
part of this archived exploration.
