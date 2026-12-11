# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.StepType.Tabs.Hooks do
  @moduledoc """
  The Hooks tab of One step type (#63): "Around every step", the four places where the engine and
  the plugins act (before the step, the step, after it, when it fails) with their number of hooks,
  and "Hooks on this step type", every hook in the order it runs. The hooks come from
  `MishkaAutomation.Engine.Hooks` (the engine's own acts, then the plugins mishka_installer holds on
  each step event, by priority); the step itself is its step type. A row opens the page's hook
  drawer (`"open_hook"` with its `place` and `index`), which `places/1` and `hook/3` draw.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Engine.Hooks
  alias MishkaAutomation.Events
  alias MishkaAutomation.StepType.Page.Record
  alias MishkaAutomationWeb.Components

  @cols "grid-cols-[minmax(0,1fr)_110px]"

  @typedoc "One place around a step and its hooks, in order."
  @type place :: %{
          key: String.t(),
          title: String.t(),
          text: String.t(),
          tone: atom(),
          runs: String.t(),
          hooks: [map()]
        }

  @doc "The four places around a step of `record`'s type, each with its hooks in order."
  @spec places(Record.t()) :: [place()]
  def places(record) do
    [
      %{
        key: "before",
        title: gettext("Before the step"),
        text:
          gettext(
            "The input is checked against the schema and the engine acts as the person who started the run. A plugin can stop the step here."
          ),
        tone: :ok,
        runs: gettext("Before"),
        hooks: Hooks.of_event(Events.step_before_run())
      },
      %{
        key: "step",
        title: gettext("The step"),
        text: record.summary,
        tone: :info,
        runs: gettext("As the step"),
        hooks: [
          %{
            key: record.key,
            label: record.label,
            own?: false,
            module: record.module,
            priority: 0,
            status: nil
          }
        ]
      },
      %{
        key: "after",
        title: gettext("After the step"),
        text: gettext("The output is written to the run, then every plugin here hears it."),
        tone: :ok,
        runs: gettext("After"),
        hooks: Hooks.of_event(Events.step_after_run())
      },
      %{
        key: "error",
        title: gettext("When it fails"),
        text:
          gettext(
            "The rule of the step decides: try again, or follow its error path. Every plugin here hears why."
          ),
        tone: :warn,
        runs: gettext("On error"),
        hooks: Hooks.of_event(Events.step_on_error())
      }
    ]
  end

  @doc """
  The hook at `index` of the place `key`, with what the drawer says of it: its place, its order in
  it, what it can do, the place's note, where it comes from and its plugin's package (`plugin`, nil
  when no package holds it). Nil when there is none (a plugin turned off since).
  """
  @spec hook([place()], String.t(), non_neg_integer()) :: map() | nil
  def hook(places, key, index) do
    with %{hooks: hooks} = place <- Enum.find(places, &(&1.key == key)),
         %{} = hook <- Enum.at(hooks, index) do
      %{
        hook: hook,
        title: hook.label,
        where:
          gettext("%{place}, %{n} of %{total}",
            place: place.title,
            n: index + 1,
            total: length(hooks)
          ),
        place: place.title,
        order: gettext("%{n} of %{total}", n: index + 1, total: length(hooks)),
        can: can(key, hook),
        does: does(key, hook),
        note: place.text,
        from: from(hook),
        plugin: plugin(hook)
      }
    end
  end

  defp can("step", _hook), do: gettext("It is the step")
  defp can("before", _hook), do: gettext("Can stop the step")
  defp can("error", %{own?: true}), do: gettext("Decides what happens next")
  defp can("error", _hook), do: gettext("Only tells")
  defp can(_place, _hook), do: gettext("Only records")

  defp does("step", hook), do: gettext("It runs the step type itself: %{name}.", name: hook.label)
  defp does(_place, %{own?: true} = hook), do: hook.label

  defp does(_place, hook) do
    case hook.module && Code.fetch_docs(hook.module) do
      {:docs_v1, _, _, _, %{"en" => doc}, _, _} -> doc |> String.split("\n\n") |> hd()
      _none -> gettext("A plugin on this event of the engine.")
    end
  end

  defp plugin(%{own?: true}), do: "mishka_automation"
  defp plugin(%{module: nil}), do: nil

  defp plugin(%{module: module}) do
    case Application.get_application(module) do
      nil -> nil
      app -> to_string(app)
    end
  end

  defp from(%{own?: true}), do: "mishka_automation"
  defp from(%{module: nil}), do: gettext("Not installed")

  defp from(%{module: module}) do
    case Application.get_application(module) do
      nil -> inspect(module)
      app -> "#{app} (#{inspect(module)})"
    end
  end

  @impl true
  def update(assigns, socket),
    do: {:ok, assign(socket, record: assigns.record, places: places(assigns.record))}

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :cols, @cols)

    ~H"""
    <div class="grid grid-cols-1 gap-4 lg:grid-cols-12" data-testid="step-type-hooks">
      <Components.card
        title={gettext("Around every step")}
        sub={
          gettext(
            "Four places where the engine and the plugins act. A plugin developer never touches the engine."
          )
        }
        class="lg:col-span-7"
        body_class="px-5 pt-3 pb-4"
      >
        <ol class="m-0 flex list-none flex-col gap-2 p-0">
          <li
            :for={place <- @places}
            class="flex items-start gap-3 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3.5 py-3"
            data-testid={"step-type-place-#{place.key}"}
          >
            <Components.dot tone={place.tone} />
            <div class="min-w-0 flex-1">
              <div class="text-[12.5px] font-bold text-[#17161a]">{place.title}</div>
              <div class="text-xs font-medium text-[#6f6d68]">{place.text}</div>
            </div>
            <Components.chip>
              {ngettext("1 hook", "%{count} hooks", length(place.hooks))}
            </Components.chip>
          </li>
        </ol>
      </Components.card>
      <Components.card
        title={gettext("Hooks on this step type")}
        sub={gettext("In the order they run. Press one to see what it does.")}
        class="overflow-hidden lg:col-span-5"
        body_class="pt-3"
      >
        <div role="table">
          <Components.list_head cols={@cols}>
            <span>{gettext("Plugin and hook")}</span>
            <span>{gettext("Runs")}</span>
          </Components.list_head>
          <%= for place <- @places, {hook, index} <- Enum.with_index(place.hooks) do %>
            <Components.list_row
              cols={@cols}
              phx-click="open_hook"
              phx-value-place={place.key}
              phx-value-index={index}
              data-testid="step-type-hook-row"
            >
              <span class={["truncate text-xs font-semibold text-[#17161a]", Components.mono_font()]}>
                {hook.label}
              </span>
              <span class="text-xs font-medium text-[#6f6d68]">{place.runs}</span>
            </Components.list_row>
          <% end %>
        </div>
      </Components.card>
    </div>
    """
  end
end
