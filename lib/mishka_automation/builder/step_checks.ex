# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.StepChecks do
  @moduledoc """
  The Checks of a step (#336): what its output has to pass before the run goes on, a row each: what
  the check is, which value of the step it reads, what it is compared with, and what happens when it
  fails. A rule is one of the everyday comparisons an example of a suite has
  (`MishkaAutomation.Evals.Page.RuleRows`); any other check that runs on a step, one of an extension
  too, is offered by its name with what it costs. Saved as you type
  (`MishkaAutomation.Builder.Typed`), so a row that says too little yet is kept as it is and the Audit
  names it (`MishkaAutomation.Workflow.Definition.checks/1`).

  Above them are the packs of checks of the site the step uses (`packs`, #337): each is one line of
  the step's checks (`MishkaAutomation.Evals.Packs.ref/2`), with the profile the step is on.

  A value is named from the step itself, `output.title`, so a copy of the step checks its own.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.{StepChecks, Typed}
  alias MishkaAutomation.Evals.{Packs, Profile}
  alias MishkaAutomation.Evals.Page.RuleRows
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.StepType.Output

  @whole "output"

  mishka_gervaz do
    form do
      identity do
        name :step_checks
      end

      source do
        actions do
          create :keep
          read :read
        end

        access :update, false
      end

      fields do
        field :packs, :multi_select do
          options &StepChecks.pack_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Packs of checks") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Shared checks. One that joins a pack is on here from the next run."
              )
            end
          end
        end

        field :checks, :key_list do
          options &StepChecks.row_keys/1
          row_label fn _row, index -> dgettext("mishka_gervaz", "Check {$n}", n: index + 1) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Checks of this step only") end
            add_label fn -> dgettext("mishka_gervaz", "+ Add a check") end
            remove_label fn -> dgettext("mishka_gervaz", "Remove") end
          end
        end
      end

      hooks do
        on_validate &Typed.changed/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :keep do
      accept [:packs, :checks]
      manual Typed.Kept
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :packs, {:array, :string}, public?: true, default: []
    attribute :checks, {:array, :map}, public?: true, default: []
  end

  @doc """
  The packs the step may use (`offered` of the form's defaults, as
  `MishkaAutomation.Evals.Packs.offered/2` reads them), and those it uses that are gone.
  """
  @spec pack_options(map()) :: [{String.t(), String.t()}]
  def pack_options(%{defaults: defaults}) do
    offered = defaults[:offered] || []
    gone = (defaults[:packs] || []) -- Enum.map(offered, & &1.key)

    for(pack <- offered, do: {pack_name(pack), pack.key}) ++
      for key <- gone, do: {dgettext("mishka_gervaz", "A pack that is gone"), key}
  end

  defp pack_name(%{off: nil} = pack), do: pack.name
  defp pack_name(pack), do: dgettext("mishka_gervaz", "{$pack} (off)", pack: pack.name)

  @doc "What one row asks."
  @spec row_keys(map()) :: [keyword()]
  def row_keys(state) do
    [
      [
        name: :rule,
        type: :select,
        mode: :search,
        span: 2,
        label: dgettext("mishka_gervaz", "The check"),
        placeholder: dgettext("mishka_gervaz", "Pick a check"),
        options: kinds()
      ],
      [
        name: :path,
        type: :select,
        mode: :search,
        span: 2,
        label: dgettext("mishka_gervaz", "What it reads"),
        placeholder: dgettext("mishka_gervaz", "All of its output"),
        options: state.defaults[:looks] || []
      ],
      [
        name: :value,
        type: :textarea,
        label: dgettext("mishka_gervaz", "Compared with"),
        placeholder:
          dgettext("mishka_gervaz", "For a rule: a number or a text; several texts one a line")
      ],
      [
        name: :when_fails,
        type: :select,
        span: 2,
        label: dgettext("mishka_gervaz", "When it fails"),
        options: whens()
      ]
    ]
  end

  @doc "What a failed check may do."
  @spec whens() :: [{String.t(), String.t()}]
  def whens do
    [
      {dgettext("mishka_gervaz", "Keep the step from going on"), "hold"},
      {dgettext("mishka_gervaz", "Ask a person"), "ask"},
      {dgettext("mishka_gervaz", "Only write it down"), "note"}
    ]
  end

  # The checks with a name of their own first, then the comparisons.
  defp kinds do
    named =
      for grader <- Plugins.all(:checks),
          key = Plugins.key(grader),
          key not in RuleRows.ours(),
          values = Plugins.values(grader),
          :step in values.runs_on,
          do: {grader.info().label <> " · " <> costs(values.cost), key}

    named ++
      for {words, key} <- RuleRows.kinds(), key not in ["acts", "acts_not"] do
        {Gettext.dgettext(MishkaCmsCore.Gettext, "mishka_gervaz", words) <>
           " · " <> costs(:free), key}
      end
  end

  defp costs(:model), do: dgettext("mishka_gervaz", "asks a model each time")
  defp costs(_free), do: dgettext("mishka_gervaz", "free")

  @doc "What a check of the step `type` with `settings` may read, `{words, path}`."
  @spec looks(String.t(), map() | nil) :: [{String.t(), String.t()}]
  def looks(type, settings) do
    own =
      with {:ok, module} <- Plugins.fetch(:step_types, type),
           do: Output.entries(module, settings) || Output.entries(module)

    names =
      if is_list(own), do: for(%{name: name} <- own, do: {name, "output." <> name}), else: []

    [{dgettext("mishka_gervaz", "All of its output"), @whole} | names]
  end

  @doc "The rows of `checks`, as the form shows them, and `looks` with every value they read."
  @spec opened([map()], [{String.t(), String.t()}]) :: %{
          packs: [String.t()],
          checks: [map()],
          looks: list()
        }
  def opened(checks, looks) do
    rows = checks |> Enum.reject(&Packs.named/1) |> Enum.flat_map(&row/1)
    known = MapSet.new(looks, &elem(&1, 1))

    more =
      for %{"path" => path} <- rows,
          is_binary(path),
          path not in known,
          uniq: true,
          do: {path, path}

    %{packs: Packs.keys(checks), checks: rows, looks: looks ++ more}
  end

  defp row(%{"check" => key} = check) do
    rows =
      case key in RuleRows.ours() do
        true -> RuleRows.rows([Map.put_new(check, "options", %{})])
        false -> [%{"rule" => key, "path" => (check["options"] || %{})["path"]}]
      end

    Enum.map(rows, fn row ->
      row |> Map.delete("soft") |> Map.put("when_fails", check["when_fails"] || "hold")
    end)
  end

  @doc """
  The checks of the typed `rows`, over those the step had (`was`): what a row does not show, a
  language or the words a site writes its own way, stays. A row with no check picked yet is none.
  """
  @spec kept([map()], [map()]) :: [map()]
  def kept(rows, was) do
    for %{"rule" => rule} = row <- rows, blank(rule) do
      row
      |> check(rule)
      |> with_options(was)
      |> Map.put("when_fails", blank(row["when_fails"]) || "hold")
    end
  end

  @doc """
  What is typed wrong in the `rows` of the form, a sentence each. A value that is still empty is the
  Audit's to say, so a row half filled in stays quiet.
  """
  @spec wrong([map()]) :: [String.t()]
  def wrong(rows) do
    for {%{"rule" => "" <> rule, "value" => "" <> value} = row, at} <- Enum.with_index(rows, 1),
        rule != "" and String.trim(value) != "",
        Plugins.fetch(:checks, rule) == :error,
        needs = RuleRows.needs(row),
        do: dgettext("mishka_gervaz", "Check {$n}: {$needs}", n: at, needs: needs)
  end

  @doc """
  The lines of the picked `packs`, those the step had as they were (`was`), all of them when the form
  sent none (`nil`). A new one starts on the profile the step is on, else on its own (`offered`).
  """
  @spec kept_packs([String.t()] | nil, [map()], [Packs.t()]) :: [map()]
  def kept_packs(nil, was, _offered), do: Enum.filter(was, &Packs.named/1)

  def kept_packs(packs, was, offered) do
    had =
      for check <- was, {key, _name} <- List.wrap(Packs.named(check)), into: %{}, do: {key, check}

    own = Map.new(offered, &{&1.key, &1.profile})
    on = Profile.of(was)

    for key <- packs, blank(key) do
      had[key] || Packs.ref(key, to_string(on || own[key] || :standard))
    end
  end

  defp check(row, rule) do
    case Plugins.fetch(:checks, rule) do
      {:ok, _named} ->
        path = blank(row["path"])
        %{"check" => rule, "options" => if(path, do: %{"path" => path}, else: %{})}

      :error ->
        row |> Map.put("path", blank(row["path"]) || @whole) |> RuleRows.loose()
    end
  end

  defp blank(value) when value in [nil, ""], do: nil
  defp blank(value), do: value

  defp with_options(%{"check" => key, "options" => options} = check, was) do
    case Enum.find(was, &(&1["check"] == key and key not in RuleRows.ours())) do
      %{"options" => %{} = had} ->
        %{check | "options" => had |> Map.delete("path") |> Map.merge(options)}

      _new ->
        check
    end
  end
end
