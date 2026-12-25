# 80. A workflow answers inside the action that asks

2026-12-25, for #146 and #147. "Before a post is published, look for banned words and say yes, or no with a sentence on
the form." The code that fires a `before_*` event is inside its own database transaction and reads what comes back, so
the answer cannot be a run that begins later. It also must never be the reason that nobody can publish.

## The decision

- **The event says whether it is answered**, not the person: an event whose caller reads an answer is answered, any
  other starts a run in the background. The core's `before_*` events are answered (the data is a changeset), and an
  extension says it of its own with `answer:` on `automation:trigger_events`. An `after_*` event offers no answer: the
  thing has happened and nobody reads one.
- **The workflow runs in memory (ADR 0017), beside the action, never in it.** The tap in the action's process starts one
  helper and waits. It is linked to nothing, runs no query, and one reference is both the helper's monitor and the
  address of its answer, so a late answer never lands in the mailbox of a page or a request.
- **The action waits on its own clock**: the trigger's `timeout_ms`, 800 by default, at most what the site allows
  (2,000, which a master may raise to 5,000). Then the helper is killed, and the run ends at the same moment.
- **No answer is not a no.** A run that is late, fails, raises, finds no place or says nothing leaves it to the trigger's
  fallback, "Let it pass" unless a person chose "Refuse it" and wrote the sentence.
- **A workflow that is switched off is not there.** Automation off, the workflow paused or archived, the trigger off, or
  the site's memory runs off, paused or durable: the action goes on as if there were no workflow, whatever the fallback
  says. Switching a thing off must never stop a site from publishing. #146 asked for the fallback here.
- **It only reads.** What the action is about to write is locked by it, so a step that wrote there would wait for the
  action, which waits for the step. The Audit and a publish refuse a step that changes something, one that waits, a web
  call that may take longer than the action waits, and a path that ends with no "Answer the caller". A step that asks a
  model is a warning.
- **One workflow answers an event of a site.** Two answers cannot both go back. A publish, a switch-on and a resume refuse
  the second by name. Two that got in at the same moment are settled with no lock: the older trigger answers, and the
  other's card says it is not asked.
- **At most eight actions of a node wait at once**, and never more than a third of the database's connections, since an
  action and its run may each hold one. One more gets the fallback at once; it never stands in a line.

## What it costs

- A site with no such workflow pays one lookup in memory on an event another site answers, and nothing on an event no site
  answers. The other plugins of the event run in their order with the same data, and are never halted.
- The installer needs no change on one server. Its plan of taps of its own (mishka-group/mishka_installer#131) would put a
  wait into the path of every extension's events; here only an event a workflow answers waits.
- The run sees the database as it was before the action. The values the action is about to write are in its input.
