# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.AnswerShapePart do
  @moduledoc """
  "A good answer" on the Checks of a step that reads an outside service, in the Builder (#345): a
  person looks at the newest answer the step got, reads what is different from the good ones, and
  remembers it. The first one puts the check "The answer has the shape of its good ones"
  (`MishkaAutomation.Evals.Check.AnswerShape`) on the step; each later one widens the shape. What is
  kept is the fields and their kinds (`MishkaAutomation.Evals.AnswerShape`), in the draft: a change is
  one undo step, and the live version reads the new shape once the workflow is published.

  The answer is read when a person asks for it, the newest of the step's runs they may read; until
  then the part costs no query.

  Attributes: `id`, `step` (the chosen node), `session`, `current_user`.

  ## Test ids

  `answer-shape`, `answer-shape-field` (with `data-path`), `answer-shape-look`,
  `answer-shape-found`, `answer-shape-difference`, `answer-shape-remember`, `answer-shape-forget`.
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Evals.AnswerShape
  alias MishkaAutomation.Evals.Check.AnswerShape, as: Rule
  alias MishkaAutomation.{Plugins, Shapes, StepRun}
  alias MishkaAutomation.SiteClock
  alias MishkaAutomation.Tools.Use
  alias MishkaAutomationWeb.Builder.Parts
  alias MishkaAutomationWeb.Run.Words
  alias MishkaCmsBuilder.DocumentSession

  @shown 20

  @doc "Whether `step` reads the answer of an outside service: a web address, a tool of an outside server."
  @spec for?(map()) :: boolean()
  def for?(%{type: "http"}), do: true

  def for?(%{type: type, data: data}),
    do: match?("outside:" <> _tool, Use.tool_of(Map.put(data || %{}, "type", type)))

  @impl true
  def mount(socket), do: {:ok, assign(socket, found: nil)}

  @impl true
  def update(assigns, socket), do: {:ok, assign(socket, assigns)}

  @impl true
  def render(assigns) do
    shape = shape(assigns.step)
    paths = shape["paths"] || []

    assigns =
      assign(assigns,
        shape: shape,
        first: Enum.take(paths, @shown),
        rest: Enum.drop(paths, @shown)
      )

    ~H"""
    <section
      id={@id}
      class="rounded-[10px] border border-(--pb-border) p-3"
      data-testid="answer-shape"
    >
      <h4 class="m-0 text-[12px] font-bold text-(--pb-ink)">{gettext("A good answer")}</h4>
      <p class="mt-1 mb-0 text-[11.5px] font-medium text-(--pb-text-hint)">
        {gettext(
          "Remember an answer you looked at. When a later one misses a field, has another kind of value or an empty one, the step stops before anything reads it."
        )}
      </p>
      <div :if={@first != []} class="mt-2">
        <p class="m-0 text-[11.5px] font-bold text-(--pb-text-2)">{remembered(@shape)}</p>
        <.fields paths={@first} />
        <details :if={@rest != []} class="mt-1">
          <summary class="cursor-pointer text-[11.5px] font-bold text-(--pb-focus)">
            {gettext("{$count} more fields", count: length(@rest))}
          </summary>
          <.fields paths={@rest} />
        </details>
        <p class="mt-1.5 mb-0 text-[11px] font-medium text-(--pb-text-hint)">
          {gettext(
            "It checks that the fields are there and of the right kind. It cannot tell a weight from a price."
          )}
        </p>
      </div>

      <div
        :if={@found}
        class="mt-2 rounded-[8px] bg-(--pb-subtle) p-2.5"
        role="status"
        data-testid="answer-shape-found"
      >
        <p class="m-0 text-[11.5px] font-bold text-(--pb-ink)">{@found.said}</p>
        <ul :if={@found.lines != []} class="m-0 mt-1 list-none p-0">
          <li
            :for={line <- @found.lines}
            class="text-[11.5px] font-medium text-(--pb-text-2) [overflow-wrap:anywhere]"
            data-testid="answer-shape-difference"
          >
            {line}
          </li>
        </ul>
      </div>

      <div class="mt-2 flex flex-wrap gap-2">
        <Parts.small
          id={"#{@id}-look"}
          click="look"
          target={@myself}
          data-testid="answer-shape-look"
        >
          {gettext("Look at the last answer")}
        </Parts.small>
        <Parts.small
          :if={@found && @found.remember?}
          id={"#{@id}-remember"}
          click="remember"
          target={@myself}
          data-testid="answer-shape-remember"
        >
          {if @first == [],
            do: gettext("It is a good one"),
            else: gettext("It is fine: remember it too")}
        </Parts.small>
        <Parts.small
          :if={@first != []}
          id={"#{@id}-forget"}
          click="forget"
          target={@myself}
          danger
          data-testid="answer-shape-forget"
        >
          {gettext("Forget them")}
        </Parts.small>
      </div>
    </section>
    """
  end

  attr(:paths, :list, required: true)

  defp fields(assigns) do
    ~H"""
    <ul class="m-0 mt-1 list-none p-0">
      <li
        :for={field <- @paths}
        class="flex items-baseline gap-2 text-[11.5px] font-medium text-(--pb-text-2)"
        data-testid="answer-shape-field"
        data-path={field["path"]}
      >
        <code class="min-w-0 flex-auto font-mono text-[11px] text-(--pb-ink) [overflow-wrap:anywhere]">
          {if field["path"] == "", do: gettext("The whole answer"), else: field["path"]}
        </code>
        <span class="flex-none">{about(field)}</span>
      </li>
    </ul>
    """
  end

  defp about(%{"kinds" => kinds, "always" => always?, "empty" => empty?}) do
    [
      Rule.kinds(kinds),
      if(not always?, do: gettext("not always there")),
      if(empty? and kinds != [], do: gettext("may be empty"))
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" · ")
  end

  defp remembered(shape) do
    gettext(
      ".input {$count :number}\n.match $count\none {{1 good answer remembered}}\n* {{{$count} good answers remembered}}",
      count: shape["answers"] || 1
    )
  end

  @impl true
  def handle_event("look", _params, socket),
    do: {:noreply, assign(socket, :found, looked(socket))}

  def handle_event("remember", _params, %{assigns: %{found: %{answer: answer}}} = socket) do
    %{step: step} = socket.assigns
    shape = AnswerShape.remember(shape(step), answer, SiteClock.page_today())

    label =
      plain("default", gettext_noop("Remembered a good answer of {$step}"), step: step.label)

    {:noreply, written(socket, checks(step, shape), label)}
  end

  def handle_event("forget", _params, %{assigns: %{step: step}} = socket) do
    label = plain("default", gettext_noop("Forgot the good answers of {$step}"), step: step.label)
    kept = Enum.reject(had(step), &(&1["check"] == key()))
    {:noreply, written(socket, kept, label)}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp written(%{assigns: %{step: step, session: session}} = socket, checks, label) do
    ops = [%{"kind" => "set_data", "id" => step.id, "path" => ["checks"], "value" => checks}]

    Parts.if_editing(socket, session.token, fn socket ->
      case DocumentSession.apply_ops(session.token, ops, label,
             actor: socket.assigns.current_user,
             params: %{"id" => session.resource_id}
           ) do
        {:ok, _session} -> assign(socket, :found, nil)
        {:error, reason} when is_binary(reason) -> Parts.say(socket, :error, reason)
        {:error, _reason} -> Parts.say(socket, :error, gettext("It stays."))
      end
    end)
  end

  ## The checks of the step

  defp key, do: Plugins.key(Rule)

  defp had(%{data: data}), do: Shapes.to_data((data || %{})["checks"] || [])

  defp shape(step) do
    case Enum.find(had(step), &(&1["check"] == key())) do
      %{"options" => %{"shape" => %{} = shape}} -> shape
      _none -> %{}
    end
  end

  defp checks(step, shape) do
    had = had(step)

    case Enum.find_index(had, &(&1["check"] == key())) do
      nil ->
        had ++ [%{"check" => key(), "options" => %{"shape" => shape}, "when_fails" => "hold"}]

      place ->
        List.update_at(had, place, fn check ->
          Map.update(check, "options", %{"shape" => shape}, &Map.put(&1 || %{}, "shape", shape))
        end)
    end
  end

  ## The newest answer

  defp looked(%{assigns: %{step: step, session: session} = assigns}) do
    case newest(assigns) do
      nil ->
        %{
          answer: nil,
          remember?: false,
          lines: [],
          said:
            gettext("This step was not answered yet. Try the draft, or run the workflow once.")
        }

      %{output: output, inserted_at: at} ->
        answer = AnswerShape.answer(output)
        found = compared(shape(step), answer)

        Map.merge(found, %{
          answer: answer,
          said: said(found, Words.clock_of(at, site_id(session)))
        })
    end
  end

  defp compared(shape, answer) do
    case AnswerShape.any?(shape) do
      false ->
        first = AnswerShape.remember(nil, answer, SiteClock.page_today())

        lines =
          for %{"path" => path} = field <- Enum.take(first["paths"], @shown),
              path != "",
              do: path <> ": " <> about(field)

        %{lines: lines, remember?: true, faults: 0, new: length(first["paths"]) - 1, first?: true}

      true ->
        %{differences: found, new: new} = AnswerShape.differences(shape, answer)

        lines =
          for(one <- found, do: place(one.path) <> ": " <> Rule.said(one)) ++
            for(path <- new, do: path <> ": " <> gettext("it is new"))

        %{
          lines: Enum.take(lines, @shown),
          remember?: lines != [],
          faults: length(found),
          new: length(new),
          first?: false
        }
    end
  end

  defp place(""), do: gettext("The whole answer")
  defp place(path), do: path

  defp said(%{first?: true, new: count}, at),
    do:
      gettext(
        ".input {$count :number}\n.match $count\n0 {{The answer of {$at} is one value, with no fields.}}\none {{The answer of {$at} has 1 field.}}\n* {{The answer of {$at} has {$count} fields.}}",
        count: count,
        at: at
      )

  defp said(%{faults: 0, new: 0}, at),
    do: gettext("The answer of {$at} has the shape of the good ones.", at: at)

  defp said(%{faults: 0}, at),
    do: gettext("The answer of {$at} has every field of the good ones, and new ones.", at: at)

  defp said(_changed, at), do: gettext("The answer of {$at} is not like the good ones.", at: at)

  defp newest(%{session: session, step: step, current_user: actor}) do
    StepRun
    |> Ash.Query.filter(
      run.workflow_id == ^session.resource_id and step_id == ^step.id and type == ^step.type and
        recorded == false and outcome == "ok" and not is_nil(output)
    )
    |> Ash.Query.select([:id, :output, :inserted_at])
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.read(actor: actor, tenant: site_id(session))
    |> case do
      {:ok, [newest]} -> newest
      _none -> nil
    end
  end

  defp site_id(session), do: (session.meta || %{})[:site_id] || session.site_id
end
