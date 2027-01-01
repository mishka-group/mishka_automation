# 42. A provider is a row, a key is a connection, a job names a model

2026-12-21. #255, the plan on #18.

## Why

The Settings page drew its model providers, models and jobs from samples kept in site settings
(`StandIns`). A real call needs a provider with an address and a key, models a site may turn off,
and for each job the model, the effort and what to do when that model cannot answer. Kept as one
settings map, none of that could be checked against the rest (a job naming a model that is gone,
a judge grading its own writer), read in one query, or reached by the MCP hub as actions.

## The decision

1. **A provider is a row of the site** (`MishkaAutomation.ModelProvider`): its kind (a plugin on
   `"automation:models"`), name, address, wire, extra headers, limits, whether it may run with
   no person (`unattended`), and whether it is off with a reason. A site may have two of a kind
   ("Anthropic", "Anthropic for the night jobs"). A kind with no row is still listed, not
   connected, and its first key or setup makes the row.
2. **A key is a connection of the site** (`MishkaAutomation.ModelProviderKey` links one): the
   secret stays in the connection, sealed as every connection's is, and never in a provider's
   headers (the secret header names are refused). Each link says when it is used (always, when a
   person started the run, when nobody did, or as a spare).
   Every AI step of the site pays with it, whoever runs it, so it is a connection for the whole
   site (Who may use it: Everyone on the site): another one is refused when the link is saved, and
   at the call when it changed since. A model call asks nothing more of the connection's own rules:
   whether it may work with nobody there is the link's `use` and the provider's `unattended`.
3. **A model is a row of its provider** (`MishkaAutomation.Model`): one the plugin lists, or one
   added by hand by its id. It takes a job only once its conformance test passed
   (`conformance_at`, set by the test's own action, which no person may call; #263).
4. **A job names a model** (`MishkaAutomation.ModelJob`, one row per job and site): the model, the
   effort and a fallback model or "stop". The rows' rules refuse a model of another site, one off
   or untested, a fallback that is the model itself, and a job that must differ from another
   (Judge from Writing) sharing a model with it, as its model or its fallback; jobs saved
   together are checked against each other, so a swap is one save. `MishkaAutomation.AI.Models.for_job/3` answers the model, effort, key and
   fallback in four queries, and says why it fell back (telemetry
   `[:mishka_cms, :automation_ai, :fell_back]`).

## What it costs

- Four tables where there was one settings key, and a site's first visit to a provider makes its
  row.
- A provider is one site's, so its address alone may name several. A master on All sites opens it with its site
  in the address, and the page says whose it is.
- The usage numbers on the cards are still samples until #257's rows feed them (#268).
