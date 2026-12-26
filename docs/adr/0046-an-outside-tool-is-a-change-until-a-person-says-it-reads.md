# 46. An outside tool is a change until a person says it only reads

2026-12-22. #186, finding 4 of `docs/hub-security-review.md`.

## Why

The MCP spec calls a tool's annotations hints: a client does not decide what a tool may do from
those of a server it does not trust. The hub cannot see what an outside server does with a call, so
only a person who knows the server can say that a tool of it reads and changes nothing.

## The decision

1. **`readOnlyHint` is a claim.** A tool of an outside server is a change (`risk: :outside`) until a
   person who may change what the site's tools do confirms that it only reads, with a why. A
   read-only key may not call it before that, and "Ask first, except reading" asks.
2. **Only what the server says can be confirmed.** A tool the server does not call a read stays a
   change; the site can still let it run alone by its policy (8).
3. **`destructiveHint` only makes it stricter.** Such a tool is a permanent change, whatever else its
   server says of it, and nobody can confirm it.
4. **A confirmation is of the tool the person saw.** It is kept with a hash of each part: the server
   (its row, kind and address), the tool's name, its schemas, its title and description, and its
   annotations. When one differs, the tool is a change again and its page says which part changed.
5. **It is read where the tool is built** (`Hub.Servers.ReadClaim`, from `Hub.Servers.hub_tools/1`),
   so the hub, code mode, a workflow step, an agent step and the Library cannot differ.
6. **It is a site's own setting** (`automation.tools.reads`) beside the tools' policies, written with
   its line of the activity log in one transaction (`ToolChange :record`, a person's to do, never an
   agent's). It is read from the settings' memory, so a listing asks no query more.
7. **A server's list is read again each hour** by the minute's health check, so a changed tool is
   seen with nobody pressing Refresh.

8. **"On its own" stands on the same mark** (2026-12-26). A site may let any outside tool run alone.
   The choice is kept with the mark of the tool the person saw (`automation.tools.alone`), in its own
   transaction.
   When a part differs the tool asks first in every door (`Settings.StandIns.policy_of/2`) until a
   person chooses again, and its page and the Library say so. Whoever may change what a tool does is
   told in their bell when a live workflow uses it, once for one change of its server. A choice made
   before there were marks takes the mark of the tool as its server's row lists it, before the next
   write of that row (`Resources.Changes.ToolsRunAlone`), so nobody is asked again for a tool that
   stayed the same. "Asks first" and "Never" need no mark: they hold for whatever the tool becomes.

## What it costs

- A person confirms each reading tool of a new server once, from its page or the server's Tools tab.
- A server that rewords a description loses its confirmation, and its "On its own", until a person
  reads it again.
- The list of a server each person signs in to is read again only when a person refreshes it: the
  job has no sign-in there.
- A server that changes what a tool does and not what it says of it is not noticed. Nothing on this
  side can notice it.
