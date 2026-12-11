# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

# gervaz's pagination handler, `use`d to change the page size of Load more, checks a page size its
# own callers never pass as nil (MishkaGervaz.Table.Web.DataLoader.PaginationHandler.load_page/5).
#
# phoenix_live_view's `JS.dispatch/2` and `JS.set_attribute/2,3` have no @spec, so Dialyzer reads
# the `%JS{}` they return with its `ops` list open, which breaks `Phoenix.LiveView.JS.t()`'s own
# opaque `internal` type.
#
# ash_lua's `AshLua.Eval.run/2` has a success typing narrower than its own `run_opts` spec: it
# keeps only the manifest options (`manifest`, `otp_app`, `labels`…), so every call that also
# passes `actor`, `tenant`, `lua` or `source`, as its docs ask, reads as one that never returns.
#
# Elixir's `MapSet.new/0` returns its struct's literal default while `MapSet.new/1,2`, `put/2` and
# `Enum.into/2` return an OTP 29 `:sets` set, whose type is opaque (`MapSet` itself says it is
# not opaque, on purpose). A set that starts empty and then grows holds both, which Dialyzer reads
# as an opaque mismatch on every `member?/2` and `put/2` of it.
#
# The control map's Checks and Evals boxes read the sample numbers of `Control.Sample.guards/0`,
# fixed above zero until the AI steps plugin records them, so their "all well" branch is dead
# for now; the boxes are written for the real numbers.
#
# Ash's `Ash.Query.aggregate/5` takes a relationship path (`List.wrap/1` in its body), but its
# @spec says `atom()`, so the Library's count of a tool's calls through `[:runs, :step_runs]` reads
# as a call that never succeeds, and what follows it as never called (the compiler still reports
# every unused private function).
[
  {"lib/mishka_automation_web/run/table_pages.ex", :guard_fail},
  {"lib/mishka_automation_web/builder/parts.ex", :contract_with_opaque},
  {"lib/mishka_automation_web/overview/parts.ex", :contract_with_opaque},
  {"lib/mishka_automation/script.ex", :no_return},
  {"lib/mishka_automation/hooks/saved_templates.ex", :call_without_opaque},
  {"lib/mishka_automation/settings/installed.ex", :call_with_opaque},
  {"lib/mishka_automation/settings/installed.ex", :call_without_opaque},
  {"lib/mishka_automation/workflow/draft.ex", :call_with_opaque},
  {"lib/mishka_automation/workflow/draft.ex", :call_without_opaque},
  {"lib/mishka_automation_web/library/page.ex", :call_without_opaque},
  {"lib/mishka_automation_web/control/map.ex", :pattern_match},
  {"lib/mishka_automation/tools/use.ex", :call},
  {"lib/mishka_automation/tools/use.ex", :unused_fun}
]
