# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Fragments.Plugin do
  @moduledoc """
  What a module of every plugin kind declares (`MishkaAutomation.Plugins`): its key, the words a
  page shows for it, and the guarded_struct module of its own options. Each kind's contract
  (`MishkaAutomation.CardClass`, `MishkaAutomation.PipeKind`, …) takes it as a fragment and adds
  its own fields and callbacks:

      use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  The text is translated with the core's backend, `MishkaCmsCore.Gettext`.
  """

  use Spark.Dsl.Fragment, of: GuardedStruct
  import GuardedStruct, only: [guardedstruct: 2]

  guardedstruct gettext: MishkaCmsCore.Gettext do
    field :key, String.t(),
      enforce: true,
      derives: "validate(string, regex=^[a-z][a-z0-9_]*(\\.[a-z][a-z0-9_]*)?$)",
      doc: "Unique within its kind; an extension's starts with its own name and a dot."

    field :label, String.t(), enforce: true, translate: true, doc: "The name a page shows."

    field :summary, String.t(),
      enforce: true,
      translate: true,
      doc: "One sentence on what it does."

    field :settings, module(),
      doc: "The guarded_struct module of its own options (a template's questions), or nil."
  end
end
