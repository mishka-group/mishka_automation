# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.LibraryBulk do
  @moduledoc """
  A test extension that fills the Library (#192): a family "Bulk" holding 30 step types
  (`probe.bulk_01` to `probe.bulk_30`), a family "Dozen" holding 12 and a family "Thirteen"
  holding 13, each step naming its family, and 7 more families of one step each
  (`probe.shelf_1` to `probe.shelf_7`). `families/0` and `steps/0` are the modules its hooks add.
  """

  @counts [{"bulk", "Bulk", 30}, {"dozen", "Dozen", 12}, {"thirteen", "Thirteen", 13}] ++
            for(n <- 1..7, do: {"shelf_#{n}", "Shelf #{n}", 1})

  for {key, label, count} <- @counts do
    family = "probe." <> key

    Module.create(
      Module.concat([__MODULE__, Family, Macro.camelize(key)]),
      quote do
        @moduledoc false
        use MishkaAutomation.StepFamily,
          key: unquote(family),
          label: unquote(label),
          summary: unquote("The #{label} shelf of a test."),
          tone: :action

        @impl true
        def member?(_info), do: false
      end,
      Macro.Env.location(__ENV__)
    )

    for n <- 1..count do
      step = "probe.#{key}_" <> String.pad_leading("#{n}", 2, "0")

      Module.create(
        Module.concat([__MODULE__, Step, Macro.camelize(key) <> "#{n}"]),
        quote do
          @moduledoc false
          use MishkaAutomation.StepType,
            key: unquote(step),
            label: unquote("#{label} #{n}"),
            summary: "A tile of a test shelf.",
            family: unquote(family),
            kind: :tool,
            effect: :none,
            repeat: :harmless,
            outcomes: ["ok"]

          @impl Jido.Action
          def run(_params, _context), do: {:ok, %{outcome: "ok", output: %{}}}
        end,
        Macro.Env.location(__ENV__)
      )
    end
  end

  @doc "The family modules, in shelf order."
  @spec families() :: [module()]
  def families do
    for {key, _label, _count} <- @counts,
        do: Module.concat([__MODULE__, Family, Macro.camelize(key)])
  end

  @doc "The step type modules."
  @spec steps() :: [module()]
  def steps do
    for {key, _label, count} <- @counts,
        n <- 1..count,
        do: Module.concat([__MODULE__, Step, Macro.camelize(key) <> "#{n}"])
  end
end

defmodule MishkaAutomation.Test.Hooks.LibraryBulkFamilies do
  @moduledoc false
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ MishkaAutomation.Test.LibraryBulk.families()}}
end

defmodule MishkaAutomation.Test.Hooks.LibraryBulkSteps do
  @moduledoc false
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ MishkaAutomation.Test.LibraryBulk.steps()}}
end
