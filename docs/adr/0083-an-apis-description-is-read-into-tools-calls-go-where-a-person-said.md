# 83. An API's description is read into tools; calls go where a person said

2026-12-25. #366.

## Why

Many services have no MCP server and publish an OpenAPI description. Its operations are what an agent
and a workflow need: a name, what it does and what it takes. The description is a text from outside.
It says where to send a call and which sign-in to use, and the hub holds the site's sealed key.

## The decision

1. **It is one more server kind.** `openapi` on `"hub:server_kinds"` lists operations in the shape an MCP
   server lists tools. The row, the checks of a definition, the door, the cards, the claim to read
   (ADR 0046), the breaker, the call log and the pages are the ones every outside server has.
2. **A person gives two addresses.** `url` is the service's own and `spec` is where the description is.
   Scheme, host and port of a call come from `url` and nothing else. An address the description names
   is shown on the server's page and never called.
3. **A request is built from fields, never from text put together.** The path and the query are set on
   the parsed `url`, each value encoded. A value that would climb out of its place in the path, or
   leaves it empty, is not sent, and the caller reads why.
4. **The key goes to `url` only.** The description is read without it, unless it is at the same scheme,
   host and port. A call follows no redirect. Headers the hub sets itself are no input of a tool, and
   the sign-in's are put last. What the query of `url` already says is no input either: the person's word stands.
5. **A tool carries the recipe of its request** in `_meta["mishka/request"]`: the method, the path and
   where each input goes. A call reads the row and nothing more. The recipe is a part of what a person
   confirms, so an operation that moves asks again.
6. **The description is read as maps with text keys**, by our own small reader. Nothing in it becomes an
   atom, a struct or a module. References are followed inside the document only, and a schema's become
   `$defs`. The size of the text, the operations, the inputs and the parts of a schema are capped. A
   text is read one at a time on a node, in a process of its own that ends at 300 MB, texts counted,
   and after 20 seconds: a real one of 9 MB takes 75 MB and a fifth of a second, and one made of tiny values
   alone takes fifty times its size.
7. **What cannot be a tool is left out with a reason** a person reads on the server's page: a file, a
   cookie, another address, a sign-in the hub has none for, an operation the service gave up.
8. **At most 50 operations become tools by themselves.** More of them would fill an agent's list with
   what nobody asked for, so a person picks, at most 200. The picks are names. One the description no
   longer lists stays picked and is no tool, so a file that is broken for an hour loses nobody's picks.
   No agent may pick: which operations of an outside service exist on the site is a person's choice.

9. **A waiting card says an operation's words of now.** All the service says of it stands on the card, as its own
   words. When a read finds other words, another shape or another address, the open cards are drawn again (ADR 0061)
   and a yes to what one showed before is refused, an agent step's review card like the others. One the service
   lists no more cannot have a yes. A change
   between the yes and the call still runs nothing, and an agent step's yes runs the card's other calls only.
10. **An input too big for a tool's schema is shortened, when a call can do without it.** Its kind and
   words stay, with a hash of all it takes under `x-not-listed`, so a confirmation and a card end when
   a part that is not shown changes. What is sent there is held to the kind. An operation that needs
   such an input is no tool: nobody could tell what they agree to.
11. **A call is held to the schema before anybody is asked.** What is missing, not taken or of the wrong kind is
   named to the caller at once, for an MCP server's tool too, and no card opens. JSV checks it: it is there already
   with the AI library, makes no atom of outside words and fetches nothing. A schema it cannot read holds a call to
   its names alone. A workflow's step hands text where a number is meant, so there a number written as text is left
   to the service.

## What was looked at

- `open_api_spex` reads a description into structs and makes atoms of the names in it.
- `ash_json_api` and Ash AI write descriptions and read none.
- `ash_json_api_wrapper` and `oapi_generator` write modules when a project is built. A person gives this
  address at run time.

## What it costs

- A GET is a claim, as an MCP server's hint is: a person confirms each reading operation once.
- Swagger 2.0, files, cookies and each person's own sign-in are not there.
- A schema that is stricter than its service refuses a call the service would have taken. The caller reads which
  argument it was. What the schema does not say, the service checks, and its refusal is an answer the caller reads.
