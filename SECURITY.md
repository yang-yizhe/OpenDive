# Security Policy

## Supported versions

| Version | Supported |
| :--- | :--- |
| 0.1.x | Yes (initial public release) |

## Reporting a vulnerability

Please use **GitHub Security Advisories** for this repository (Security → Report a vulnerability) rather than a public issue for anything that could expose users. Include the affected version, a short reproduction, and the security impact.

If private advisory reporting is unavailable, open a minimal issue asking the maintainer to enable a private channel; do not include exploit details, API keys, or private screenshots in a public issue.

## Scope

OpenDive is a local macOS operator with broad automation permissions: microphone, Accessibility and Screen Recording. Security-sensitive areas include:

- unsafe action execution, confirmation bypass, modifier release and emergency stop;
- prompt injection or stale-action replay from untrusted accessibility text;
- privacy blocking and secure-field redaction;
- API key handling and logs;
- Smart Turn/model download source handling;
- TCC/permission handling and update integrity.

Please do not test against accounts, machines, or data you do not own. Do not paste real API keys, tokens or private window contents into issues or pull requests.

## Local-first data handling

- Keys are stored in the macOS Keychain and are not written to the repository or logs.
- Audio is processed locally; when cloud reasoning is used, the current prompt, recent actions, AX summary and when needed a screenshot are sent to the provider selected by the user.
- The app has no project-operated telemetry endpoint.

See [PRIVACY.md](PRIVACY.md) for the data-flow details.
