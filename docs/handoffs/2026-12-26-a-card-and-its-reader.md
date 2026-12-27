# Handoff: a card says to each reader what they may open

2026-12-26. ADR 0061 point 7 is the rule; the glossary has the word, **Veiled card**.

- **One place says it**: `Resources.Preparations.Veiled`, on every read of `Wait` that has a reader. A new read is
  under it without a line; one that only the engine runs is named in its `except` in `resources/wait.ex`.
- **A new key of a hub card's `decision`** is shown to whoever reads the card whole only, until it is added to
  `Veiled.kept/0`. Add it there only when it can hold nothing of the record.
- **A page that reads cards for someone who looks**, as another person or with no actor, hands the reader over:
  `Veiled.for_reader(query, reader)` before `for_read` (`People.Page` does). Numbers every reader shares
  (`People.Tiles`) use the title for anyone.
- **The title that names no record** is `Hub.Asked.title_for_anyone/1`, made of the card's own `decision`, so it is
  not stored and an older card has it too. Anything that tells of a card outside its pages, a chat for one, says this
  one to whoever a permission reaches.
- **The hub's tools**: `Hub.QueryFields` keeps the card's words out of `min`, `max` and `count` of a field, since an
  aggregate never passes a read. A filter and a sort do, so the preparation answers for them.
- **What changed since a card was asked** is `decision["since"]`, beside the body and not in it, and is drawn through
  `Decisions.Card.since/1`: while the card is open, and never on an ended one.
- **A press** is compared with the card as its reader reads it (`Press`, `as_read/2` of the Decisions page). The
  preparation gives both the same card, since both are read with the same reader.
- **The rights a card is held to** are those its person had when it asked, in `acts_with` of `Wait` (ADR 0061 point 8).
  Only `Decisions.Audience.hub_lock/1` reads them, in SQL. Keep the column out of `decision`, of every read, answer and
  message: it says what a person holds. A host needs `mix ash.codegen` and `mix ash.migrate` for it and its index.
- **What is one person's own** is their card alone (ADR 0061 point 9): `Knowledge.OwnCall.mark/4` says it when a call
  asks, `Audience.hub_lock/1` answers `:own` to everyone else, and `MayAnswer` lets them end it and nothing more. A new
  Knowledge resource that one person alone reads needs a clause in `OwnCall`. Tests:
  `test/mishka_automation_web/own_note_card_test.exs`.
- **A person who may use the hub no more** ends their open cards: `Hub.AskedCard.person_gone/2`, from
  `Hooks.PeoplePermissions` and the three `Hooks.AccountRemoved*`. A site that closes its hub to its users, or a person
  taken off an MCP's own list, writes no account, so those cards wait for their time; nobody can run them meanwhile.
- **A key or sign-in that is revoked** ends the cards it asked: `Hub.AskedCard.client_gone/2`, from
  `HubClient :revoke` (`Resources.Changes.HubEndCards`), the one action every way of ending a client goes through.
  One that ran out by its date is met by `key_over?/1`, when its card is opened or said yes to. A yes that was given
  before stands, though nobody fetches it. Tests: `test/mishka_automation/decisions/key_gone_test.exs`.
- **Who asks** is the line under an agent's title: `MishkaAutomationWeb.Decisions.Asker`, from
  `Hub.Asked.asker/1`. A new list that draws a card adds `Asker.acts_as/1` to the ids it names people with, then
  `Asker.named/2`; a row that is itself a link takes `Asker.text/1`. A veiled card has no such line, and its title
  names no agent. `decision["client_id"]` is what the link is made of; a card older than it has the line without one.
- **A notice** says who asks in its first words, since the bell shows one line: `Hub.Asked.told/1`, "Claude Code
  (access key prices) wants to …". An agent's own name goes through `Hub.Asked.own_name/1` wherever it is said, and a
  title from before that is worded again as it is read (`Hub.Asked.titled/2`, in `Preparations.Veiled`).
- **The app of a call** is that of its session: `Hub.ClientApp.named/3`, from the signed session id of
  `ClientApp.session/1`. Tests: "the app a card names" in `test/mishka_automation_web/hub_strict_door_test.exs`.
- **A card that ended** is drawn by `ended_card/1` of the Decisions page at every width.
- Tests: `test/mishka_automation_web/card_reader_test.exs`. The deck makes 14 queries with an open card and 7 on
  Answered, a run page 14, as before; one
  more when the open card is an agent's and its reader may open the hub's clients (the link). Who asks:
  `test/mishka_automation_web/decisions_asker_test.exs`.
