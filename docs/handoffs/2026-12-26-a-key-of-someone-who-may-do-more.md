<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# A key of someone who may do more, and four small finds

| Part | Where |
| --- | --- |
| Who may give a key more than it has; asked once a page load, handed to the page's parts as `gives?` | `HubActsAs.may_give?/2`, `Live.Admin.Dashboard.Hub.Client` |
| Rotate is there for them only; Revoke stays for who manages the hub | `Hooks.HubPage.rotatable?/1` |
| Change can only make such a key do less, and says so | `Hub.Page.ScopeForm`, `KeyWindow.less_only?/1` |
| Hub messages a minute show what applies; less than twice the calls is refused | `Settings.SiteLimits.save/4` |
| Why a draft does not start, the step's name first | `Workflow.Unreadable.draft/2` |
| The face beside who gave a card | `Decisions.Parts.given_face/2` |

## Gotchas

- Hub messages left as they were are not checked: raising the calls alone raises the messages with them.
- gervaz puts the field's label before an error that does not end as a sentence: a refusal a person reads ends with a full stop.
