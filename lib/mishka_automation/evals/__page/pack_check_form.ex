# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Page.PackCheckForm do
  @moduledoc """
  "New check" on Checks and learning (#337, design board Checks) as mishka_gervaz declares it: the
  pack it joins, its name, what kind of check it is and what it asks, from which profile it is on, and
  what happens when it fails.

  A check is one that is installed (`MishkaAutomation.Plugins`, `:checks`): a comparison
  (`MishkaAutomation.Evals.Page.RuleRows`) or a check a plugin brings, with its own options
  (`MishkaCmsCoreWeb.Forms.GuardedKeys`). No command is typed here: a verifier, which runs something
  real, comes from a plugin, and the kind is offered once one is there.

  Its window hands the site and its `packs` (`{name, key}`) in the defaults. A master who shows every site
  picks the site first (`MishkaAutomation.Helpers.SiteField`), and the packs are read then. Saved through
  `MishkaAutomation.CheckPack :add_check` as the person.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.StepChecks
  alias MishkaAutomation.Evals.Packs
  alias MishkaAutomation.Evals.Page.{PackCheckForm, RuleRows}
  alias MishkaAutomation.Evals.Profile
  alias MishkaAutomation.Helpers.{AsIs, SiteField}
  alias MishkaAutomation.{Plugins, Scope}
  alias MishkaAutomation.StepType.Condition
  alias MishkaAutomationWeb.{FormState, Pickers}
  alias MishkaCmsCoreWeb.Forms.GuardedKeys

  mishka_gervaz do
    form do
      identity do
        name :check_pack_check
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      layout do
        columns 2
      end

      fields do
        field :site_id, :relation do
          resource MishkaCmsCore.Runtime.Site
          restricted true
          show_on :create
          readonly &SiteField.handed?/1
          display_field :name
          search_field :name
          mode :search

          ui do
            span 2
            label &SiteField.label/0
          end
        end

        field :pack, :select do
          required true
          depends_on :site_id
          options &PackCheckForm.packs/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Pack") end
          end
        end

        field :name, :text do
          max_length 60

          ui do
            label fn -> dgettext("mishka_gervaz", "Name") end
            placeholder fn -> dgettext("mishka_gervaz", "Title length") end
          end
        end

        field :kind, :choice_cards do
          default "rule"
          options &PackCheckForm.kinds/0

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Kind of check") end
          end
        end

        field :check, :select do
          mode :search
          required true
          options &PackCheckForm.checks/1

          ui do
            label fn -> dgettext("mishka_gervaz", "The check") end
            placeholder fn -> dgettext("mishka_gervaz", "Pick a check") end
          end
        end

        field :path, :text do
          max_length 200
          visible &PackCheckForm.reads?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "What it reads") end
            placeholder fn -> dgettext("mishka_gervaz", "output.title") end

            description fn ->
              dgettext("mishka_gervaz", "Empty: all of the step's output.")
            end
          end
        end

        field :value, :textarea do
          visible &PackCheckForm.valued?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Compared with") end
            rows 2

            placeholder fn ->
              dgettext("mishka_gervaz", "A number or a text; several texts one a line")
            end
          end
        end

        field :options, :key_map do
          options &PackCheckForm.option_keys/1
          visible &PackCheckForm.options?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "How it asks") end
            description &PackCheckForm.asks_text/1
          end
        end

        field :timeout, :number do
          default 30
          min 1
          max 120
          visible &PackCheckForm.slow?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Give up after (seconds)") end

            description fn ->
              dgettext("mishka_gervaz", "No answer in time is \"unknown\", and the step waits.")
            end
          end
        end

        field :from, :segmented do
          default "standard"
          options &PackCheckForm.profiles/0

          ui do
            label fn -> dgettext("mishka_gervaz", "On from the profile") end
          end
        end

        field :when_fails, :select do
          default "hold"
          options &PackCheckForm.whens/1

          ui do
            label fn -> dgettext("mishka_gervaz", "When it fails") end
          end
        end
      end

      submit do
        create do
          label fn -> dgettext("mishka_gervaz", "Add the check") end
          loading_label fn -> dgettext("mishka_gervaz", "Adding…") end
        end
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      description "Adds the check the form says to its pack through `CheckPack :add_check`, as the person."

      accept [
        :site_id,
        :pack,
        :name,
        :kind,
        :check,
        :path,
        :value,
        :options,
        :timeout,
        :from,
        :when_fails
      ]

      manual __MODULE__.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :site_id, :uuid, public?: true
    attribute :pack, :string, public?: true, allow_nil?: false
    attribute :name, :string, public?: true, constraints: [max_length: 60]

    attribute :kind, :atom,
      public?: true,
      default: :rule,
      constraints: [one_of: [:rule, :verifier, :judge]]

    attribute :check, :string, public?: true, allow_nil?: false
    attribute :path, :string, public?: true, constraints: [max_length: 200]
    attribute :value, :string, public?: true, constraints: [max_length: 4000]
    attribute :options, :map, public?: true, default: %{}
    attribute :timeout, :integer, public?: true, default: 30, constraints: [min: 1, max: 120]
    attribute :from, :string, public?: true, default: "standard"
    attribute :when_fails, :string, public?: true, default: "hold"
    attribute :kept, :term, public?: true
  end

  @doc "The packs of the form's site: those its window handed, or one read of the site a master picked, and none before."
  @spec packs(map()) :: [{String.t(), String.t()}]
  def packs(%{defaults: %{packs: packs}}) when is_list(packs), do: packs

  def packs(state) do
    with site_id when is_binary(site_id) <- Pickers.site_id(state),
         %{} <- Scope.at(state.current_user, site_id) do
      for pack <- Packs.all(site_id), do: {pack.name, pack.key}
    else
      _no_site -> []
    end
  end

  @doc "The kinds of check, one that no plugin brings yet not to be picked."
  @spec kinds() :: [keyword()]
  def kinds do
    [
      [
        value: "rule",
        label: dgettext("mishka_gervaz", "A rule"),
        description:
          dgettext(
            "mishka_gervaz",
            "Plain code. A field is there, a number is in range, a text holds a word."
          )
      ],
      kind(
        :verifier,
        dgettext("mishka_gervaz", "A verifier"),
        dgettext("mishka_gervaz", "Runs something real, like the tests, and reads its result."),
        dgettext("mishka_gervaz", "No plugin brings a verifier yet.")
      ),
      kind(
        :judge,
        dgettext("mishka_gervaz", "A judge"),
        dgettext(
          "mishka_gervaz",
          "A model reads the work against rules you write. Never the model that wrote it."
        ),
        dgettext("mishka_gervaz", "No judge can read a step yet.")
      )
    ]
  end

  defp kind(kind, label, about, none) do
    case named(kind) do
      [] -> [value: to_string(kind), label: label, description: none, disabled: true]
      _some -> [value: to_string(kind), label: label, description: about]
    end
  end

  @doc "The checks of the picked kind, the comparisons after the named ones."
  @spec checks(map()) :: [{String.t(), String.t()}]
  def checks(state) do
    case FormState.value(state, :kind, "rule") do
      "verifier" ->
        named(:verifier)

      "judge" ->
        named(:judge)

      _rule ->
        named(:rule) ++
          for {words, key} <- RuleRows.kinds(), key not in ["acts", "acts_not"] do
            {Gettext.dgettext(MishkaCmsCore.Gettext, "mishka_gervaz", words), key}
          end
    end
  end

  @doc "What may happen when it fails: a judge asks a person or writes it down, and never holds the step."
  @spec whens(map()) :: [{String.t(), String.t()}]
  def whens(state) do
    case FormState.value(state, :kind, "rule") do
      "judge" -> Enum.reject(StepChecks.whens(), &match?({_words, "hold"}, &1))
      _code -> StepChecks.whens()
    end
  end

  defp named(kind) do
    for grader <- Plugins.all(:checks),
        %{key: key, kind: ^kind, runs_on: on} <- [Plugins.values(grader)],
        :step in on and key not in RuleRows.ours(),
        do: {grader.info().label, key}
  end

  @doc "Whether the picked check compares with something typed."
  @spec valued?(map()) :: boolean()
  def valued?(state) do
    case FormState.value(state, :check, nil) do
      nil -> false
      "shape" -> false
      key -> Plugins.fetch(:checks, key) == :error and Condition.valued?(key)
    end
  end

  @doc "Whether the picked check has options of its own."
  @spec options?(map()) :: boolean()
  def options?(state), do: option_keys(state) != []

  @doc "The options of the picked check, but the value it reads, which has a box of its own."
  @spec option_keys(map()) :: [keyword()]
  def option_keys(state) do
    with key when key != nil <- FormState.value(state, :check, nil),
         {:ok, grader} <- Plugins.fetch(:checks, key),
         %{settings: module} when module != nil <- Plugins.values(grader) do
      module
      |> GuardedKeys.keys()
      |> Enum.reject(&(to_string(&1[:name]) in ["path", "step"]))
      |> AsIs.placeholders()
    else
      _no_options -> []
    end
  end

  @doc "What a judge's rule and its problem are, which are easily taken for each other; nil for the others."
  @spec asks_text(map()) :: String.t() | nil
  def asks_text(state) do
    if FormState.value(state, :kind, "rule") == "judge",
      do:
        dgettext(
          "mishka_gervaz",
          "The rule says what a good answer does: \"It names no price\". The problem is what your people call it when an answer breaks the rule: \"It names a price\"."
        )
  end

  @doc "Whether the picked check reads one value; a judge reads all the step made."
  @spec reads?(map()) :: boolean()
  def reads?(state), do: FormState.value(state, :kind, "rule") != "judge"

  @doc "Whether the picked check runs something that may take its time."
  @spec slow?(map()) :: boolean()
  def slow?(state), do: FormState.value(state, :kind, "rule") != "rule"

  @doc "The profiles, as the segments say them."
  @spec profiles() :: [{String.t(), String.t()}]
  def profiles, do: Enum.map(Profile.names(), &{Profile.label(&1), to_string(&1)})
end

defmodule MishkaAutomation.Evals.Page.PackCheckForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Evals.Page.PackCheckForm` through `MishkaAutomation.CheckPack :add_check`, as the
  person on the page, on the site of the form; the site's row of a plugin's pack is made the
  first time.
  """

  use Ash.Resource.ManualCreate
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.Evals.{Judged, Packs}
  alias MishkaAutomation.Evals.Page.RuleRows
  alias MishkaAutomation.Helpers.FormSite
  alias MishkaAutomation.{Plugins, Scope}

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    typed = &Changeset.get_attribute(changeset, &1)

    with :ok <- said(typed),
         {:ok, there} <- FormSite.there(changeset, actor),
         {:ok, pack} <- Packs.row(typed.(:pack), there),
         {:ok, saved} <- Scope.update(pack, :add_check, %{check: check(typed)}, there) do
      {:ok,
       struct(changeset.resource, %{id: saved.id, kept: %{pack: saved, name: typed.(:name)}})}
    end
  end

  # What a check still needs is refused at its own box, in its words.
  defp said(typed) do
    if typed.(:check) == Judged.check(),
      do: judged(typed.(:options) || %{}),
      else: compared(typed)
  end

  defp judged(options) do
    rule = String.trim(options["rule"] || "")

    cond do
      rule == "" ->
        {:error, at_options(dgettext("errors", "Write the rule."))}

      Judged.same?(rule, options["problem"]) ->
        {:error,
         at_options(
           dgettext("errors", "This says what was wrong. Write what a good answer does.")
         )}

      true ->
        :ok
    end
  end

  defp at_options(sentence), do: InvalidAttribute.exception(field: :options, message: sentence)

  defp compared(typed) do
    row = %{"rule" => typed.(:check), "value" => typed.(:value)}

    with :error <- Plugins.fetch(:checks, row["rule"]),
         "" <> sentence <- RuleRows.needs(row) do
      {:error, InvalidAttribute.exception(field: :value, message: sentence)}
    else
      _enough -> :ok
    end
  end

  @doc "The check the typed values say (`typed` answers each by its name)."
  @spec check((atom() -> term())) :: map()
  def check(typed) do
    typed.(:check)
    |> asked(typed)
    |> Map.merge(%{
      "name" => typed.(:name),
      "from" => typed.(:from),
      "when_fails" => when_fails(typed.(:kind), typed.(:when_fails)),
      "timeout_seconds" => typed.(:timeout)
    })
  end

  # The judge's list does not offer "hold", which a form that changed its kind still has.
  defp when_fails(:judge, "hold"), do: "ask"
  defp when_fails(_kind, when_fails), do: when_fails

  defp asked(key, typed) do
    path = blank(typed.(:path))

    case Plugins.fetch(:checks, key) do
      {:ok, _named} ->
        options = typed.(:options) || %{}

        %{
          "check" => key,
          "options" => if(path, do: Map.put(options, "path", path), else: options)
        }

      :error ->
        RuleRows.loose(%{"rule" => key, "path" => path || "output", "value" => typed.(:value)})
    end
  end

  defp blank(value) when value in [nil, ""], do: nil
  defp blank(value), do: value
end
