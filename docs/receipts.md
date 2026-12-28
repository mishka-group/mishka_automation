# Receipts: what the CMS itself verified

A tool answers "ok" when its action returned. A receipt says what the CMS found afterwards: the row
read back from the database, the broadcast sent, the job done, the page that showed it. The two may
disagree, and the receipt is the one to believe.

How an operation declares its stages is the core's guide `agent-receipts.md`. This page is what
Automation does with a receipt.

## Keep them

"Keep agent receipts" in the CMS settings turns them on for the server. While it is off nothing is
kept, asked or slowed. The core keeps a receipt for an hour, in the memory of the node that ran the
operation. Automation saves each one of a site that installed it (`MishkaAutomation.Receipt`), from a
process of its own after the operation returned, for as many days as the site's settings say.

A receipt holds ids, names, statuses and times, and for each stage a few plain values that were
expected and seen. It never holds content, a form's values, a prompt, a key or a person's name or
address.

| Status | It means |
|---|---|
| Verified | every stage the operation requires was verified |
| Failed | one stage found something else |
| Partly verified | nothing failed, and a required stage was not verified, or still waits |
| Not verified | no stage could say |

### On more than one node

The saved row is the one place every node reads, so a page, a tool and a script say the same on any of
them. A stage that is known late is merged into it (`MishkaAutomation.Receipts.Merge`), from the node
that ran the operation or from the one its job ended on: that stage keeps the node's name, and the
trace says "seen on". A stage only moves forward, and a failed one is never made verified by another
node. The status is the core's rule on the merged stages. A page of another node that saw the change
says so the same way (`MishkaAutomation.Receipts.FarJobs`).

### For months

Every night, for each site and in this order:

1. The day's receipts are counted by hour, operation and status, with their median time
   (`MishkaAutomation.ReceiptCount`), and the counts are kept a year. The Control room draws the last
   30 days of them.
2. Receipts older than "Keep agent receipts for" (7 days) go, then the oldest over 50,000.
3. Receipts older than "Remove the evidence of agent receipts after" (30 days) keep their summary and
   the stage that stopped them, and lose what was expected and seen.
4. The rows and bytes that are left go to the log and to telemetry.

## Read them

- **Control room**, the source "Receipts": status, who, operation and node narrow the log, a trace id
  opens the stages, and "Stopped here" marks the one that stopped it.
- **A file**: "Export the log" with "Agent receipts" writes the receipts the filters show, as JSON
  lines, CSV or OpenTelemetry. What was expected and seen is in it only when the text is kept.
- **One run** and its Turns: each step or call that changed something says "Receipt: verified", or
  where it stopped. A step that ran once for each item says how all of them ended, "Receipts: 198
  verified, 2 failed", and each count opens those in the Control room, on that run alone
  (`?trace=<run id>&only=1&source=receipt&rstatus=failed`). An item tried again counts by its last try.
- **An agent** is told `"receipt"` beside the answer of a tool, and reads one with `receipts.read` and
  the newest with `receipts.recent` on the MCP hub ([mcp-hub.md](mcp-hub.md)).
- **A script** reads `/v1/tenant/admin/mishka-automation/receipt` and `/:id` of the site's JSON:API,
  once the host names the domain (`TODO.md`).
- **IEx**, and a terminal:

```elixir
MishkaAutomation.Receipts.recent(site: "shop.example.com", status: :failed)
MishkaAutomation.Receipts.show("rcpt_4k2example")
MishkaAutomation.Receipts.tail(operation: "blog:blog_post:publish")
```

```sh
mix mishka_automation.receipts --site shop.example.com --status failed --since 60 --json
```

Every way asks the same rule: the reader holds "Agent receipts", the receipt's site is theirs, and
they hold a permission the operation names. One that fails the rule reads as "not found".

## Act on them

- **An alert**: New alert in the Control room, with the source "Receipts", an operation, a status and
  the stage that did not pass. It tells only people who may read what it counts, and its decision card
  is one for each failure, not one for each receipt (`MishkaAutomation.Alert.OnReceipts`).
- **A workflow**: the CMS event `mishka_automation:receipt:finished`
  (`MishkaAutomation.Receipts.Finished`), or the template "Look at a change the CMS could not verify".
  Only when, such as `status is not "verified" and source is "agent"`, keeps it to what matters.
- **A check** of an eval suite, `cms.receipt` (`MishkaAutomation.Receipts.Check`): only a verified
  receipt passes. A missing one is "no result", and a site that keeps none skips it.

## For your extension

The receipt's page opens the record your operation changed. A record whose gervaz table has a
`route` that is a page of the dashboard's menu opens that list with no code of yours ("Open its
list"). Open the record itself, with your own words:

```elixir
defmodule MyShop.Hooks.ReceiptLinks do
  use MishkaInstaller.Event.Hook, event: "automation:receipt:links", initial: %{priority: 50}

  @impl true
  def call(%{operation: "my_shop:product:" <> _action, subject_id: id} = data) when is_binary(id),
    do: {:reply, %{data | link: %{label: "Open the product", path: "/admin/shop/products/#{id}"}}}

  def call(data), do: {:reply, data}
end
```

The link shows only to a person who may open its page, by the page's entry in the menu, and who may
read the record; a record that is gone says it was deleted.

Assert one in a test, with `{:mishka_automation, "~> 0.0", only: :test}` or as the dependency you
have:

```elixir
import MishkaAutomation.Test.ReceiptAssertions

setup :keep_receipts

test "a publish is read back from the database", ctx do
  publish!(ctx.product)

  assert_receipt "my_shop:product:publish",
    status: :verified,
    stages: [db_read_back: :verified],
    subject_id: ctx.product.id
end
```

A failed assertion prints the receipt in words. `with_receipts/1` turns them on for one function and
answers what was made in it, and `receipt_stage/2` is one stage for a finer check.

| Event | What it is for |
|---|---|
| `agent:receipt:finished` | the core's: a receipt ended, or got a late stage. Automation saves it here |
| `automation:receipt:links` | the page of the record a receipt is about |
| `automation:event:write` | a source of the Control room's log; the receipts are one |
| `mishka_automation:receipt:finished` | a saved receipt has its answer: what a workflow starts on |

| Telemetry | When |
|---|---|
| `[:mishka_cms, :automation_receipts, :saved]` | a site's batch was saved (`MishkaAutomation.Receipts.Writer`) |
| `[:mishka_cms, :automation_receipts, :dropped]` | receipts, or late stages, were not saved, with the reason |
| `[:mishka_cms, :automation_receipts, :counted]` | a site's receipts were counted by the hour (`MishkaAutomation.Receipts.Counts`) |
| `[:mishka_cms, :automation_receipts, :purged]` | a slice of the nightly job (`MishkaAutomation.Resources.Actions.PurgeReceipts`) |
| `[:mishka_cms, :automation_receipts, :size]` | the rows and bytes a site keeps after its night |
| `[:mishka_cms, :automation_alert, :told]` | an alert told its people (`MishkaAutomation.Alert.Watch`) |
