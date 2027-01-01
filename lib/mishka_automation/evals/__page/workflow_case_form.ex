# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Page.WorkflowCaseForm do
  @moduledoc """
  "Add a case" and "Edit the case" on the page of a workflow's eval suite (#330, design board Suite):
  its name, what the workflow is started with, asked as its own start asks it
  (`MishkaAutomationWeb.FieldTypes.RunInput`) or typed as data, the rules its answer is held to, one row
  each (`MishkaAutomation.Evals.Page.RuleRows`), the verifiers that run something real on it
  (`MishkaAutomation.Evals.Page.VerifierRows`) or the rules a judge reads, one a line
  (`MishkaAutomation.Evals.Judged`), and whether it is held back. A judge's rules must pass only once that judge has proven itself on them; until then
  the form says what is missing.

  As data it is the example's whole input: `"start"`, `"start_key"` and `"given"`, the answers of steps
  it does not run (`MishkaAutomation.AI.Evals.Workflow`).

  A suite that is of one tool, one prompt or one bot asks what the draft of its subject is started with
  (`c:MishkaAutomation.Evals.Subject.of/2`) in the same way; the first rule of a tool's case is that it is
  asked for.

  It is the `case_form` of `MishkaAutomation.AI.Evals.Workflow`: a suite's page opens it with `defaults/2`
  and saves it through `MishkaAutomation.EvalCase :add` or `:edit` (`:master_add`, `:master_edit` for a
  master), as the person on the page; the answer is the case, its `kept`.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.TryInput
  alias MishkaAutomation.Evals
  alias MishkaAutomation.Evals.Check.Read
  alias MishkaAutomation.Evals.{Judged, Trial}
  alias MishkaAutomation.Evals.Page.{RuleRows, VerifierRows, WorkflowCaseForm}
  alias MishkaAutomation.Helpers.RunStart
  alias MishkaAutomation.{Meanwhile, Schema, Workflow}
  alias MishkaAutomation.Tools.Use
  alias MishkaAutomation.Workflow.{Definition, Draft}
  alias MishkaAutomationWeb.FieldTypes.RunInput
  alias MishkaAutomationWeb.FormState

  mishka_gervaz do
    form do
      identity do
        name :eval_workflow_case
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :case do
          fields [
            :opened,
            :name,
            :typed,
            :start_key,
            :input,
            :file_id,
            :data,
            :grader,
            :verified,
            :judged,
            :judged_must,
            :rules,
            :held
          ]
        end
      end

      fields do
        field :opened, :hidden

        field :name, :text do
          required true
          max_length 120

          ui do
            label fn -> dgettext("mishka_gervaz", "Name") end

            placeholder fn ->
              dgettext("mishka_gervaz", "A page with no news on it")
            end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Say what the case is about. It shows in lists and reports."
              )
            end
          end
        end

        field :typed, :segmented do
          default "form"
          options &WorkflowCaseForm.typed_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "Input") end
          end
        end

        field :start_key, :select do
          options &WorkflowCaseForm.starts/1
          visible &WorkflowCaseForm.starts?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Start") end
          end
        end

        field :input, RunInput do
          options &RunInput.rows/1
          visible &WorkflowCaseForm.form?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "What it starts with") end

            description fn ->
              dgettext("mishka_gervaz", "The same names as in a real run.")
            end
          end
        end

        field :file_id, :relation do
          resource MishkaCmsCore.Runtime.Media
          display_field :name
          search_field :name
          mode :search
          load &RunInput.files/2
          visible &WorkflowCaseForm.file?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Or a file") end

            placeholder fn ->
              dgettext("mishka_gervaz", "Choose a file from the media library")
            end
          end
        end

        field :data, :json do
          visible &WorkflowCaseForm.data?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Its input as data") end
            rows 6

            description fn ->
              dgettext(
                "mishka_gervaz",
                "start is what it starts with. given holds the answers of steps it does not run, by the step's id: an outcome and an output each."
              )
            end
          end
        end

        field :grader, :choice_cards do
          default "rule"
          options &WorkflowCaseForm.grader_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "Who decides if it passed?") end
          end
        end

        field :verified, :key_list do
          visible &WorkflowCaseForm.verifier?/1
          options &WorkflowCaseForm.verifier_keys/1

          row_label fn _row, index ->
            dgettext("mishka_gervaz", "Verifier {$n}", n: index + 1)
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "What it runs") end
            add_label fn -> dgettext("mishka_gervaz", "+ Add a verifier") end
            remove_label fn -> dgettext("mishka_gervaz", "Remove") end
          end
        end

        field :judged, :textarea do
          visible &WorkflowCaseForm.judge?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Rules for the judge") end
            rows 3

            placeholder fn ->
              dgettext(
                "mishka_gervaz",
                "It does not promise a refund.\nIt asks for the order number again."
              )
            end

            description &WorkflowCaseForm.judged_text/1
          end
        end

        field :judged_must, :toggle do
          visible &WorkflowCaseForm.proven?/1

          ui do
            label fn ->
              dgettext("mishka_gervaz", "The case fails when it breaks one of these")
            end

            note fn ->
              dgettext(
                "mishka_gervaz",
                "Off, the pass mark of the site decides how many of them it must meet."
              )
            end
          end
        end

        field :rules, :key_list do
          options &WorkflowCaseForm.rule_keys/1
          row_label fn _rule, index -> dgettext("mishka_gervaz", "Rule {$n}", n: index + 1) end

          ui do
            label fn -> dgettext("mishka_gervaz", "What a good answer has") end
            add_label fn -> dgettext("mishka_gervaz", "+ Add a rule") end
            remove_label fn -> dgettext("mishka_gervaz", "Remove") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Plain code reads these. Whether an action would take what it is handed is always checked, with no rule for it."
              )
            end
          end
        end

        field :held, :segmented do
          default "false"
          options &WorkflowCaseForm.held_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "Set") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "A held-back case is never shown to a lesson or a prompt proposal. Keep about one case in four held back."
              )
            end
          end
        end
      end

      hooks do
        on_error &MishkaAutomationWeb.Meanwhile.on_error/2

        before_save &RunStart.before_save/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      accept [
        :opened,
        :suite_id,
        :site_id,
        :case_id,
        :name,
        :typed,
        :start_key,
        :input,
        :file_id,
        :data,
        :grader,
        :verified,
        :judged,
        :judged_must,
        :rules,
        :held
      ]

      manual WorkflowCaseForm.Save
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :opened, :string do
      public? true
      constraints trim?: false, max_length: 5_000
      description "What the record was when the form opened (`MishkaAutomation.Meanwhile`)."
    end

    attribute :suite_id, :uuid, allow_nil?: false, public?: true
    attribute :site_id, :uuid, public?: true
    attribute :case_id, :uuid, public?: true

    attribute :name, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 1, max_length: 120]

    attribute :typed, :atom,
      public?: true,
      default: :form,
      constraints: [one_of: [:form, :data]]

    attribute :start_key, :string, public?: true, constraints: [max_length: 40]
    attribute :input, :map, public?: true, default: %{}
    attribute :file_id, :uuid, public?: true
    attribute :data, :map, public?: true

    attribute :grader, :atom,
      public?: true,
      default: :rule,
      constraints: [one_of: [:rule, :verifier, :judge]]

    attribute :verified, {:array, :map}, public?: true, default: []

    attribute :judged, :string, public?: true, constraints: [max_length: 3000]
    attribute :judged_must, :boolean, public?: true, default: false
    attribute :rules, {:array, :map}, public?: true, default: []
    attribute :held, :boolean, public?: true, default: false

    attribute :kept, :struct,
      public?: true,
      constraints: [instance_of: MishkaAutomation.EvalCase]
  end

  @doc "The line under the window's title."
  @spec says() :: String.t()
  def says, do: dgettext("mishka_gervaz", "An input, and what a good answer to it has.")

  @doc """
  What the form starts with for the case it edits, or for a new one, in the `suite` of a workflow that
  `actor` may read: the boxes of its start, its starts when it has more than one, and what a rule may
  look at. Two reads: the workflow and its live version.
  """
  @spec defaults(MishkaAutomation.EvalCase.t() | nil, %{suite: struct(), actor: map()}) :: map()
  def defaults(kase, %{suite: suite, actor: actor}) do
    draft = draft(suite, actor)

    kase
    |> written()
    |> Map.merge(started(draft, (kase && kase.input) || %{}))
    |> Map.merge(ruled(draft, suite, (kase && kase.expect) || []))
    |> Map.merge(judged(suite, (kase && kase.expect) || []))
    |> verified((kase && kase.expect) || [])
  end

  defp written(nil), do: %{case_id: nil, name: nil, held: "false"}

  defp written(kase) do
    %{
      case_id: kase.id,
      opened: kase |> kept() |> Meanwhile.opened(),
      name: kase.name,
      held: to_string(kase.held)
    }
  end

  @doc "What `kase` has of what the form saves, as one value (`MishkaAutomation.Meanwhile`)."
  @spec kept(MishkaAutomation.EvalCase.t()) :: map()
  def kept(kase), do: %{example: Map.take(kase, [:name, :input, :expect, :held])}

  defp started(draft, input) do
    start = input["start"] || %{}
    rows = boxes(draft, start)

    starts =
      for {key, name} <- Draft.start_names(draft["triggers"], draft["groups"]), do: {name, key}

    %{
      typed: if(input["given"] in [nil, %{}], do: "form", else: "data"),
      starts: starts,
      start_key: input["start_key"] || starts |> List.first({nil, nil}) |> elem(1),
      input_rows: rows,
      free?: TryInput.free?(draft["inputs"]),
      input: Map.new(start, fn {name, value} -> {name, RunStart.boxed(value)} end),
      input_given: start,
      file_id: Enum.find_value(rows, &(&1[:kind] == :file && start[&1.name])),
      data:
        Map.merge(
          %{"start" => %{}, "given" => %{}},
          Map.take(input, ["start", "start_key", "given"])
        )
    }
  end

  # How far the judge may be trusted is read only for a case that has rules for it.
  defp judged(suite, expect) do
    case Judged.texts(expect) do
      [] ->
        %{grader: "rule", judged: nil, judged_must: false, standing: []}

      rules ->
        bench = Judged.bench(suite)

        %{
          grader: "judge",
          judged: Enum.join(rules, "\n"),
          judged_must: Enum.any?(expect, &(&1["check"] == Judged.check() and &1["must"] == true)),
          standing: for(rule <- rules, said = Judged.standing(bench, rule), do: {rule, said})
        }
    end
  end

  # A case a judge decides too opens on the judge; its verifiers stay as they are.
  defp verified(defaults, expect) do
    case {VerifierRows.rows(expect), defaults.grader} do
      {[], _grader} ->
        first = with [{_words, key} | _more] <- VerifierRows.offered(), do: [%{"check" => key}]
        Map.put(defaults, :verified, first)

      {rows, grader} ->
        grader = if grader == "rule", do: "verifier", else: grader
        Map.merge(defaults, %{verified: rows, grader: grader})
    end
  end

  defp ruled(draft, suite, expect) do
    picked = RuleRows.rows(expect)

    %{
      looks:
        draft["steps"]
        |> RuleRows.looks(suite.site_id)
        |> with_picked(picked ++ VerifierRows.rows(expect)),
      rules: if(picked == [], do: [first_rule(suite, draft)], else: picked)
    }
  end

  defp first_rule(%{kind: :made}, %{
         "steps" => [%{"id" => id, "settings" => %{"fields" => [%{"name" => field} | _more]}}]
       }),
       do: %{"rule" => "holds", "path" => "steps.#{id}.output.answer.#{field}"}

  defp first_rule(%{kind: :made}, %{"steps" => [%{"id" => id} = step]}) do
    case Use.tools_of(step) do
      [tool] -> %{"rule" => "uses", "path" => "steps.#{id}", "value" => tool}
      _none_or_more -> %{"rule" => "holds", "path" => "steps.#{id}.output.text"}
    end
  end

  defp first_rule(_suite, _draft), do: %{"rule" => "holds"}

  @doc "The draft of the workflow of `suite` its trials run, as `actor` may read it; empty without one."
  @spec draft(struct(), map()) :: map()
  def draft(%{kind: :made} = suite, _actor) do
    case Evals.of(suite) do
      {:ok, draft} -> draft
      _none -> %{}
    end
  end

  def draft(suite, actor) do
    case Ash.get(Workflow, suite.workflow_id,
           action: :read_any,
           actor: actor,
           load: [:live_version]
         ) do
      {:ok, workflow} -> workflow |> Trial.tested(%{}) |> elem(0)
      {:error, _refused} -> %{}
    end
  end

  # A name the start does not ask for any more still shows, so nothing of the case is lost unseen.
  defp boxes(draft, start) do
    read = Definition.input_names(draft)
    rows = Schema.input_rows(draft["inputs"], read, Definition.input_groups(draft))
    named = MapSet.new(rows, & &1.name)

    rows ++
      for {name, value} <- Enum.sort(start), name not in named, do: RunStart.row(name, value)
  end

  # A path a rule reads that no step offers now stays one of the choices, as it is written.
  defp with_picked(looks, rows) do
    known = MapSet.new(looks, &elem(&1, 1))

    looks ++
      for %{"path" => path} <- rows,
          is_binary(path),
          path not in known,
          uniq: true,
          do: {path, path}
  end

  @doc "What one rule asks: what it looks at, how it compares, what with, and whether it only advises."
  @spec rule_keys(map()) :: [keyword()]
  def rule_keys(state) do
    [
      [
        name: :path,
        type: :select,
        mode: :search,
        span: 2,
        label: dgettext("mishka_gervaz", "What it looks at"),
        placeholder: dgettext("mishka_gervaz", "Pick a step or one of its values"),
        options: state.defaults[:looks] || []
      ],
      [
        name: :rule,
        type: :select,
        span: 2,
        label: dgettext("mishka_gervaz", "A good answer"),
        options:
          for(
            {words, key} <- RuleRows.kinds(),
            do: {Gettext.dgettext(MishkaCmsCore.Gettext, "mishka_gervaz", words), key}
          )
      ],
      [
        name: :value,
        type: :textarea,
        label: dgettext("mishka_gervaz", "Compared with"),
        placeholder: dgettext("mishka_gervaz", "A number or a text; several texts one a line")
      ],
      [
        name: :soft,
        type: :toggle,
        label: dgettext("mishka_gervaz", "The case may pass without it")
      ]
    ]
  end

  @doc "What one verifier asks: which one, what it looks at, and whether it only advises."
  @spec verifier_keys(map()) :: [keyword()]
  def verifier_keys(state) do
    [
      [
        name: :check,
        type: :select,
        span: 2,
        label: dgettext("mishka_gervaz", "Verifier"),
        options: VerifierRows.offered()
      ],
      [
        name: :path,
        type: :select,
        mode: :search,
        span: 2,
        label: dgettext("mishka_gervaz", "What it looks at"),
        placeholder: dgettext("mishka_gervaz", "Pick a step or one of its values"),
        options: state.defaults[:looks] || []
      ],
      [
        name: :soft,
        type: :toggle,
        label: dgettext("mishka_gervaz", "The case may pass without it")
      ]
    ]
  end

  @doc "The starts of the workflow, for one that has more than one."
  @spec starts(map()) :: [{String.t(), String.t()}]
  def starts(state), do: state.defaults[:starts] || []

  @doc "Whether the start is asked: with boxes, of a workflow with more than one."
  @spec starts?(map()) :: boolean()
  def starts?(state), do: form?(state) and match?([_first, _second | _rest], starts(state))

  @doc "Whether the input is asked as the workflow's start asks it."
  @spec form?(map()) :: boolean()
  def form?(state), do: not data?(state)

  @doc "Whether the input is typed as data."
  @spec data?(map()) :: boolean()
  def data?(state),
    do: to_string(FormState.value(state, :typed, state.defaults[:typed] || "form")) == "data"

  @doc "Whether the input takes a file of the media library."
  @spec file?(map()) :: boolean()
  def file?(state), do: form?(state) and RunInput.file?(state)

  @doc "How the input is given."
  @spec typed_options() :: [{String.t(), String.t()}]
  def typed_options,
    do: [
      {dgettext("mishka_gervaz", "Its start form"), "form"},
      {dgettext("mishka_gervaz", "As data"), "data"}
    ]

  @doc "The two sets of a suite."
  @spec held_options() :: [{String.t(), String.t()}]
  def held_options,
    do: [
      {dgettext("mishka_gervaz", "For learning"), "false"},
      {dgettext("mishka_gervaz", "Held back"), "true"}
    ]

  @doc "Whether a judge decides too, as the form stands."
  @spec judge?(map()) :: boolean()
  def judge?(state), do: grader(state) == "judge"

  @doc "Whether a verifier decides too, as the form stands."
  @spec verifier?(map()) :: boolean()
  def verifier?(state), do: grader(state) == "verifier"

  defp grader(state),
    do: to_string(FormState.value(state, :grader, state.defaults[:grader] || "rule"))

  @doc "Whether the judge has proven itself on every rule the case has for it, so they may be set to must pass."
  @spec proven?(map()) :: boolean()
  def proven?(state) do
    standing = state.defaults[:standing] || []
    judge?(state) and standing != [] and Enum.all?(standing, fn {_rule, said} -> said.proven? end)
  end

  @doc "What the rules for the judge are, and what it still needs before its word may stop anything."
  @spec judged_text(map()) :: String.t()
  def judged_text(state) do
    says =
      dgettext(
        "mishka_gervaz",
        "One a line, {$most} at most. Another model than the writer reads the answer against each of them. What it cannot tell is \"no result\": neither a pass nor a fail.",
        most: Judged.most()
      )

    case for {rule, %{missing: missing}} <- state.defaults[:standing] || [],
             is_binary(missing),
             do: {rule, missing} do
      [] ->
        if proven?(state), do: says, else: says <> " " <> warns()

      [{rule, missing} | _more] ->
        Enum.join([says, warns(), "\"" <> Read.short(rule) <> "\": " <> missing], " ")
    end
  end

  defp warns,
    do:
      dgettext(
        "mishka_gervaz",
        "A new rule only warns. It counts once the judge is \"proven\" on it: it agreed with enough answers your people marked."
      )

  @doc "Who decides: a rule, or a verifier or a judge beside the rules; one that is not installed is pale."
  @spec grader_options() :: [keyword()]
  def grader_options,
    do: [
      [
        value: "rule",
        label: dgettext("mishka_gervaz", "A rule"),
        description:
          dgettext("mishka_gervaz", "Plain code on the answer: a field, a number, a text.")
      ],
      [
        value: "verifier",
        label: dgettext("mishka_gervaz", "A verifier"),
        description:
          dgettext("mishka_gervaz", "Runs something real, like opening every link, and reads it."),
        disabled: VerifierRows.offered() == []
      ],
      [
        value: "judge",
        label: dgettext("mishka_gervaz", "A judge"),
        description:
          dgettext("mishka_gervaz", "A model reads the answer against rules you write."),
        disabled: not Judged.installed?()
      ]
    ]
end

defmodule MishkaAutomation.Evals.Page.WorkflowCaseForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Evals.Page.WorkflowCaseForm`: a new case through `MishkaAutomation.EvalCase
  :add` (`:master_add` for a master), or the case of `case_id` through `:edit` (`:master_edit`), as
  the person on the page. The answers of steps the case does not run and its checks no row can say
  are kept as they are: with a judge its verifiers too, which "A rule" takes off.
  """

  use Ash.Resource.ManualCreate

  alias Ash.Changeset
  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.{EvalCase, EvalSuite, Meanwhile}
  alias MishkaAutomation.Evals.Judged
  alias MishkaAutomation.Evals.Page.{RuleRows, VerifierRows, WorkflowCaseForm}
  alias MishkaAutomation.Helpers.RunStart

  @fields ~w(opened suite_id site_id case_id name typed start_key input file_id data grader verified judged judged_must rules held)a

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    values = Map.new(@fields, &{&1, Changeset.get_attribute(changeset, &1)})
    site_id = actor.site_id || values.site_id

    with {:ok, suite} <- Ash.get(EvalSuite, values.suite_id, actor: actor, tenant: site_id),
         {:ok, kase} <- kase(values.case_id, actor, site_id),
         {:ok, input} <- input(values, suite, kase, actor),
         {:ok, expect} <- expect(values, suite, kase),
         typed = %{name: values.name, input: input, expect: expect, held: values.held || false},
         {:ok, fields} <- mine(kase, values.opened, typed),
         {:ok, kept} <- save(kase, fields, suite, actor) do
      {:ok, struct(changeset.resource, Map.merge(values, %{id: Ash.UUID.generate(), kept: kept}))}
    end
  end

  # An example is one thing: what is sent and what must come out of it go together.
  defp mine(nil, _opened, typed), do: {:ok, typed}

  defp mine(kase, opened, typed) do
    with {:ok, %{example: fields}} <-
           Meanwhile.mine(opened, %{example: typed}, WorkflowCaseForm.kept(kase)),
         do: {:ok, fields}
  end

  defp kase(nil, _actor, _site_id), do: {:ok, nil}
  defp kase(id, actor, site_id), do: Ash.get(EvalCase, id, actor: actor, tenant: site_id)

  defp input(%{typed: :data, data: data}, _suite, _kase, _actor), do: {:ok, data || %{}}

  defp input(values, suite, kase, actor) do
    draft = WorkflowCaseForm.draft(suite, actor)

    with {:ok, start} <- RunStart.read(draft, suite.site_id, values.input || %{}, values.file_id) do
      {:ok,
       %{
         "start" => start,
         "start_key" => values.start_key,
         "given" => (kase && kase.input["given"]) || %{}
       }}
    end
  end

  defp expect(values, suite, kase) do
    before = kase && kase.expect

    with {:ok, judged} <- judged(values, suite, before),
         {:ok, verified} <- verified(values, before),
         {:ok, rows} <- rows(values.rules || [], judged ++ verified != []) do
      {:ok, rows ++ verified ++ judged ++ others(before, values.grader)}
    end
  end

  defp others(before, grader) do
    before
    |> RuleRows.others()
    |> Enum.reject(
      &(&1["check"] == Judged.check() or (grader != :judge and VerifierRows.ours?(&1)))
    )
  end

  defp verified(%{grader: :verifier, verified: rows}, before) do
    case VerifierRows.expect(rows || [], before) do
      {:ok, checks} -> {:ok, checks}
      {:error, why} -> {:error, InvalidAttribute.exception(field: :verified, message: why)}
    end
  end

  defp verified(_values, _before), do: {:ok, []}

  defp judged(%{grader: :judge} = values, suite, before) do
    bench = if values.judged_must, do: Judged.bench(suite)

    case Judged.expect(values.judged, before, &Judged.proven?(bench, &1)) do
      {:ok, judged} -> {:ok, judged}
      {:error, why} -> {:error, InvalidAttribute.exception(field: :judged, message: why)}
    end
  end

  defp judged(_values, _suite, _before), do: {:ok, []}

  # A case a judge or a verifier decides needs no row: one left as it opened is none.
  defp rows(rows, decided?) do
    rows = if decided?, do: Enum.reject(rows, &(&1["path"] in [nil, ""])), else: rows

    case RuleRows.expect(rows) do
      {:ok, expect} -> {:ok, expect}
      {:error, why} -> {:error, InvalidAttribute.exception(field: :rules, message: why)}
    end
  end

  defp save(nil, fields, suite, actor) do
    {action, input, tenant} =
      case actor.site_id do
        nil -> {:master_add, Map.put(fields, :site_id, suite.site_id), nil}
        site_id -> {:add, fields, site_id}
      end

    EvalCase
    |> Changeset.for_create(action, Map.put(input, :suite_id, suite.id),
      actor: actor,
      tenant: tenant
    )
    |> Ash.create()
    |> named()
  end

  defp save(kase, fields, _suite, actor) do
    action = if(actor.site_id, do: :edit, else: :master_edit)

    kase
    |> Ash.Resource.put_metadata(:tenant, actor.site_id)
    |> Changeset.for_update(action, fields, actor: actor, tenant: actor.site_id)
    |> Ash.update()
    |> named()
  end

  # What the case's own rules refuse, on the field of the form a person typed it in.
  defp named({:error, %{errors: errors}}), do: {:error, Enum.map(errors, &on_field/1)}
  defp named(answer), do: answer

  defp on_field(%{field: :expect} = error), do: %{error | field: :rules}
  defp on_field(error), do: error
end
