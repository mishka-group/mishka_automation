# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Page.Record do
  @moduledoc """
  One step type as the One step type page (#63) shows it on one site, built from its key: what the
  registry says of it (`MishkaAutomation.Plugins`), its risk class, its shelf in the builder (the
  step family that claims it, `MishkaAutomation.StepFamily.claim/2`, or Other steps), the OTP application it comes from, its settings form and its
  output, and whether the site turned it off: itself (`switch`, `MishkaAutomation.StepTypeSwitch`), or
  with the plugin that brings it (`plugin_off`, `MishkaAutomation.StepType.plugin_off/2`).

  A key no plugin registers is still a record, `missing?: true`: the page shows it as a missing
  step type, never an error, so a link to it never breaks. Its key is kept as given.

  Reading it is the registry (no query) and one query for the site's switch. `used_by`, how many
  of the site's workflows hold it, is put by the page (`MishkaAutomation.StepType.Page.Numbers.used_by/2`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{PlainWords, Plugins, StepFamily, StepType, StepTypeSwitch}
  alias MishkaAutomation.StepType.Output
  alias MishkaAutomation.StepType.Page.Fields

  @enforce_keys [:key]
  defstruct [
    :key,
    :module,
    :label,
    :summary,
    :kind,
    :effect,
    :shelf,
    :plugin,
    :output,
    :switch,
    :plugin_off,
    :site_id,
    :used_by,
    missing?: false,
    off?: false,
    fields: [],
    outcomes: []
  ]

  @typedoc "One step type on one site."
  @type t :: %__MODULE__{}

  @doc """
  The record of `key` on `site_id` (nil: no site, never off), its form's choices as `actor` may
  read them (the site's connections, see `MishkaAutomation.StepType.Page.Fields.rows/2`).
  """
  @spec of(String.t(), String.t() | nil, map() | nil) :: t()
  def of(key, site_id, actor \\ nil) when is_binary(key) do
    switch = switch(key, site_id)
    plugin = StepType.plugin_off(key, site_id)

    base = %__MODULE__{
      key: key,
      site_id: site_id,
      switch: switch,
      plugin_off: plugin,
      off?: plugin != nil or match?(%StepTypeSwitch{off: true}, switch)
    }

    case Plugins.fetch(:step_types, key) do
      {:ok, module} ->
        installed(base, module, %{site_id: site_id, actor: actor})

      :error ->
        %{
          base
          | missing?: true,
            label: PlainWords.step_type(key),
            summary: missing_summary()
        }
    end
  end

  defp installed(record, module, context) do
    info = module.info()

    %{
      record
      | module: module,
        label: info.label,
        summary: info.summary,
        kind: info.kind,
        effect: info.effect,
        outcomes: info.outcomes,
        shelf: shelf(info),
        plugin: Application.get_application(module),
        fields: Fields.rows(module, context),
        output: Output.code(module)
    }
  end

  # Its family's name, Other steps when no family claims it, or nil for a step a group's rules
  # make (`MishkaAutomation.StepFamily.claim/2`).
  defp shelf(info) do
    families = Plugins.all(:step_families)

    case {StepFamily.claim(info, families), StepFamily.made?(info)} do
      {nil, true} -> nil
      {nil, false} -> gettext("Other steps")
      {family, _made?} -> family.info().label
    end
  end

  defp switch(_key, nil), do: nil

  defp switch(key, site_id) do
    StepTypeSwitch
    |> Ash.Query.filter(key == ^key)
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  defp missing_summary,
    do: gettext("No installed plugin brings this step type.")

  @doc """
  The risk class of #63 from the type's `effect`: `:none` is "No side effect", `:undoable` "Change
  (it can undo)", `:outside` "Outside action" and `:permanent` "Always a person".
  """
  @spec risk(t()) :: String.t() | nil
  def risk(%__MODULE__{effect: :none}), do: gettext("No side effect")
  def risk(%__MODULE__{effect: :undoable}), do: gettext("Change (it can undo)")
  def risk(%__MODULE__{effect: :outside}), do: gettext("Outside action")
  def risk(%__MODULE__{effect: :permanent}), do: gettext("Always a person")
  def risk(_record), do: nil

  @doc "Where it shows in the builder, in words."
  @spec in_builder(t()) :: String.t()
  def in_builder(%__MODULE__{missing?: true}), do: gettext("Shown in rose, cannot be added")
  def in_builder(%__MODULE__{off?: true}), do: gettext("Hidden while it is off")
  def in_builder(%__MODULE__{shelf: nil}), do: gettext("Not offered: the engine adds it itself")

  def in_builder(%__MODULE__{shelf: shelf}),
    do: gettext("On the \"{$shelf}\" shelf", shelf: shelf)
end
