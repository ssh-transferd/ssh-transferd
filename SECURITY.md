# Security policy

v1.0.0 establishes the stable 1.x release line. Operate within the documented
[security model](docs/security.md), keep images updated and review their exact
release evidence before deployment. Stable versioning is not security certification.

## Supported versions

0.x releases are development releases with no production support commitment.
From v1.0.0 onward, bug fixes and security fixes
for both the server and client are provided on the **latest stable 1.x release
only**. Install the latest stable version of each image before requesting a fix.
Older 1.x versions, 0.x versions, prereleases and locally modified builds receive
no backport commitment. Immutable old image tags are not patched in place.

This policy does not promise a response deadline, a fix deadline, a minimum
maintenance period or support for future major versions. A change to supported
major versions will be documented here. Support uses GitHub Issues; suspected
vulnerabilities use the private channel below.

## Support and ordinary bugs

Use [GitHub Issues](https://github.com/ssh-transferd/ssh-transferd/issues) for
usage questions, feature requests and non-security bugs. Include the image version
or digest, architecture, Docker version and a minimal reproduction. Remove keys,
passwords, hashes, tokens and customer data from logs before sharing them.

## Report a suspected vulnerability privately

Do not open a public Issue containing vulnerability details or an exploit.
Use GitHub private vulnerability reporting: open the repository's **Security →
Advisories** page and choose **Report a vulnerability**. The private form is at
[Report a vulnerability](https://github.com/ssh-transferd/ssh-transferd/security/advisories/new).
Reports and coordination stay in GitHub; no public
email address is required by this project policy.

Describe the affected image digest/version, protocol and authentication mode,
impact, prerequisites, and steps to reproduce using disposable credentials/data.
Never send production private keys, passwords, hashes or tokens. Coordinate public
disclosure with the maintainer after assessment and a fix or mitigation.
No response-time or fix-time guarantee is currently declared.

### Maintainer status and notifications

The maintainer confirmed private vulnerability reporting is enabled and notification
delivery was successfully tested on 2026-12-16. This confirmation was provided by
the maintainer; no repository settings were changed during the local review.
Keep repository security alerts and GitHub notification settings configured. See
[GitHub's setup instructions](https://docs.github.com/en/code-security/how-tos/report-and-fix-vulnerabilities/configure-vulnerability-reporting/configure-for-a-repository).
To retest the complete reporting path after notification or maintainer changes:

1. On the repository, select **Watch → Custom → Security alerts** (or **All Activity**).
2. In your GitHub notification settings, enable the desired web/email delivery for
   watched repositories and verify your account email. This does not require making
   that address public.
3. From a separate GitHub account, submit a private report titled
   **TEST — notification delivery only — no vulnerability**, with no exploit,
   credentials or customer data. A trusted collaborator can perform this step.
4. Check the maintainer's GitHub inbox and email (including spam), confirm the
   report remains private, then reply in the private thread to test coordination.
5. Close the report as a test without publishing an advisory or requesting a CVE.
   Update the successful test date here only after confirming receipt.

If the private form becomes unavailable, do not disclose the vulnerability through
a public Issue.

See the [security model](docs/security.md) and
[stable release gates](docs/release.md#v1-readiness-review--2026-12-16).
