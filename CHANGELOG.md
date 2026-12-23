# Changelog

## 0.0.1

- Initial version
- A "Use a CMS tool" step asks a tool's rules with the values it hands over, as the hub does. A
  workflow whose step publishes a post, for example, may now ask a person first. The editor's Audit
  names such a step before a run.
- The line of a "Send an email" step says "waiting to be sent" until the mail provider took the
  email, then that it was sent, or why it was not.
- A workflow is not published while a step's tool is off, set to Never or always stopped by a rule.
  The refusal says how to change it, and a version that is live already stays live.
- A try of a template or of a step ends with the page that made it.
