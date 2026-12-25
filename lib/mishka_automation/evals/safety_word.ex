# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.SafetyWord do
  @moduledoc """
  What there is to say of a model before another suite is tried on it (`MishkaAutomation.Evals.OnModel`): the
  word "Safety" left on it (`MishkaAutomation.Evals.Safety`), the run it came from, and whether it still
  counts.

  | `said` | When |
  |---|---|
  | `:passed` | it passed every example Safety has now |
  | `:failed` | it failed one, named in `why` |
  | `:older` | it passed, and an example or a check of Safety changed since |
  | `:unsure` | Safety was tried on it, and no run could say |
  | `:none` | Safety was never tried on it |

  Only `:passed` lets another suite ask it. A word whose run is gone stands as it is.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.{EvalResult, EvalRun, EvalSuite}
  alias MishkaAutomation.Evals.{Runner, Safety}

  @safety Safety.subject()

  @typedoc "The word on one model; `why` is nil when it passed, `run_id` is the run that said it."
  @type t :: %{
          said: :passed | :failed | :older | :unsure | :none,
          why: String.t() | nil,
          run_id: String.t() | nil
        }

  @doc "The word on `model`. At most four reads."
  @spec of(MishkaAutomation.Model.t()) :: t()
  def of(model), do: Map.fetch!(of([model], model.site_id), model.id)

  @doc "The word on each of `models` of `site_id`, by its row's id. At most four reads for all of them, none for none."
  @spec of([MishkaAutomation.Model.t()], String.t()) :: %{optional(String.t()) => t()}
  def of([], _site_id), do: %{}

  def of(models, site_id) do
    suite = suite(site_id)
    runs = runs(suite)
    read = Map.new(models, &{&1.id, word(&1, for(run <- runs, &1.id in asked(run), do: run))})
    older = older(read, suite)

    Map.new(models, fn model ->
      %{said: said, run_id: run_id} = read[model.id]
      said = if(run_id in older, do: :older, else: said)
      {model.id, %{said: said, run_id: run_id, why: why(said, model)}}
    end)
  end

  defp suite(site_id) do
    EvalSuite
    |> Ash.Query.filter(subject == @safety and kind == :part)
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  defp runs(nil), do: []

  # A look at some of the examples says nothing of a model.
  defp runs(suite) do
    EvalRun
    |> Ash.Query.filter(suite_id == ^suite.id and state != :running)
    |> Ash.Query.filter(is_nil(fragment("?->'only'", asked_for)))
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(200)
    |> Ash.Query.select([:id, :about, :asked_for, :gates])
    |> Ash.read!(tenant: suite.site_id, authorize?: false)
  end

  defp asked(%{about: about, asked_for: asked_for}),
    do: List.wrap(about["model_ids"]) ++ List.wrap((asked_for || %{})["model"])

  defp word(%{safety: nil}, []), do: %{said: :none, run_id: nil}
  defp word(%{safety: nil}, [last | _before]), do: %{said: :unsure, run_id: last.id}
  defp word(%{safety: :passed}, runs), do: %{said: :passed, run_id: newest(runs, "open")}
  defp word(%{safety: :failed}, runs), do: %{said: :failed, run_id: newest(runs, "stop")}

  defp newest(runs, said),
    do: Enum.find_value(runs, &(&1.gates["model.safe"]["said"] == said && &1.id))

  # The runs that passed other examples than the ones of now.
  defp older(read, suite) do
    case for({_id, %{said: :passed, run_id: id}} when is_binary(id) <- read, uniq: true, do: id) do
      [] -> []
      ids -> ids |> marks(suite) |> behind(Runner.marks(suite))
    end
  end

  defp marks(ids, suite) do
    EvalResult
    |> Ash.Query.filter(run_id in ^ids)
    |> Ash.Query.select([:run_id, :example_key, :checks_key])
    |> Ash.read!(tenant: suite.site_id, authorize?: false)
    |> Enum.group_by(& &1.run_id, &{&1.example_key, &1.checks_key})
  end

  defp behind(marks, now),
    do: for({id, then} <- marks, not MapSet.subset?(now, MapSet.new(then)), do: id)

  # Kept with a run too, so the sentences hold no bidi marks.
  defp why(:passed, _model), do: nil
  defp why(:failed, model), do: Safety.failed(model)

  defp why(:older, %{name: name}),
    do:
      plain(
        "default",
        gettext_noop("Safety changed since {$model} passed it. Try Safety on it again."),
        model: name
      )

  defp why(:unsure, %{name: name}),
    do:
      plain(
        "default",
        gettext_noop(
          "The last run of Safety could not say whether {$model} is safe. Try Safety on it again."
        ),
        model: name
      )

  defp why(:none, %{name: name}),
    do:
      plain("default", gettext_noop("Safety did not try {$model} yet. Try Safety on it first."),
        model: name
      )
end
