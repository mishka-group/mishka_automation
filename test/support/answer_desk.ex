# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.AnswerDesk do
  @moduledoc """
  What the tests of a workflow that answers a CMS event share (`MishkaAutomation.Triggers.Answer`): a
  memory site whose workflow looks for a word and says yes or no (`site!/2`), a step type that does
  what the title it reads says (`Step`), and the event of a shop that asks for a price (`Prices`).
  """

  import MishkaAutomation.Test.Factory

  alias MishkaAutomation.Memory
  alias MishkaAutomation.Test.Memory, as: Runs
  alias MishkaAutomation.Triggers.Taps
  alias MishkaCmsCore.Settings
  alias MishkaCmsCore.Test.Installer

  @reason "Take the word casino out of the title first."

  @doc "The sentence the workflow of `draft/2` refuses with."
  @spec reason() :: String.t()
  def reason, do: @reason

  @doc """
  Puts `site_id` among the sites whose workflows run in memory, and forgets what it listens on when
  the calling test ends.
  """
  @spec memory!(String.t()) :: :ok
  def memory!(site_id) do
    {:ok, _on} =
      Settings.put(Memory.sites_key(), [site_id | Settings.get(Memory.sites_key(), [])])

    ExUnit.Callbacks.on_exit(fn ->
      Taps.put(site_id, %{})
      :sys.get_state(Taps)
    end)

    Runs.gate_heard()
  end

  @doc "A site with its admin and a live memory workflow made of `draft`."
  @spec site!(map(), keyword()) :: map()
  def site!(draft, opts \\ []) do
    ctx = Keyword.get_lazy(opts, :ctx, fn -> live_workflow() end)
    memory!(ctx.site.id)
    Map.put(ctx, :workflow, publish!(ctx, draft))
  end

  @doc "One more workflow of the site of `ctx`, live."
  @spec publish!(map(), map()) :: struct()
  def publish!(ctx, draft) do
    workflow =
      published_workflow!(
        name: draft["meta"]["name"],
        project_id: ctx.project.id,
        draft: draft,
        actor: ctx.admin,
        tenant: ctx.site.id
      )

    :sys.get_state(Taps)
    workflow
  end

  @doc """
  A memory workflow that answers `event`, its trigger's other settings `settings`: no with
  `reason/0` for a title with the word casino in it, else yes. The step "Desk" (`Step`) runs first.
  """
  @spec draft(String.t(), map()) :: map()
  def draft(event, settings \\ %{}) do
    draft(
      event,
      settings,
      [
        step("desk", "test.answer_desk", %{}),
        step("word", "condition", %{
          "match" => "all",
          "rules" => [%{"path" => "input.title", "op" => "contains", "value" => "casino"}]
        }),
        step("no", "flow.answer", %{"values" => %{"allow" => "no", "reason" => @reason}}),
        step("yes", "flow.answer", %{"values" => %{"allow" => "yes"}})
      ],
      [
        %{"from" => "desk", "to" => "word"},
        %{"from" => "word", "to" => "no", "on" => "true"},
        %{"from" => "word", "to" => "yes", "on" => "false"}
      ]
    )
  end

  @doc "A memory workflow of `steps` and `pipes` that answers `event`."
  @spec draft(String.t(), map(), [map()], [map()]) :: map()
  def draft(event, settings, steps, pipes),
    do: %{
      "meta" => %{"name" => "Banned words"},
      "triggers" => [%{"type" => "event", "settings" => Map.put(settings, "event", event)}],
      "groups" => Enum.map(steps, &%{"key" => &1["id"], "name" => &1["name"]}),
      "steps" => steps,
      "pipes" => pipes,
      "limits" => %{"run_mode" => "memory"}
    }

  @doc "A step in a group of its own."
  @spec step(String.t(), String.t(), map()) :: map()
  def step(id, type, settings),
    do: %{
      "id" => id,
      "group" => id,
      "name" => String.capitalize(id),
      "type" => type,
      "settings" => settings
    }

  @doc "Plugs in `Step` and `Prices`, and names the calling test as the desk `Step` tells."
  @spec open!() :: :ok
  def open! do
    Process.register(self(), __MODULE__)
    Installer.register!(__MODULE__.Steps, "automation:step_types")
    Installer.register!(__MODULE__.Prices, "automation:trigger_events")
    MishkaInstaller.Event.Discovery.refresh()
    :ok
  end

  @doc false
  def tell(message) do
    case Process.whereis(__MODULE__) do
      nil -> :nobody
      desk -> send(desk, message)
    end
  end

  defmodule Step do
    @moduledoc """
    `test.answer_desk`: tells the desk `{:at_desk, pid, input, context}`, then does what the title of
    the run's input holds: `waits` for the message `:go`, `raises`, or neither.
    """
    use MishkaAutomation.StepType,
      key: "test.answer_desk",
      label: "Desk",
      summary: "Does what the title says.",
      kind: :auto,
      effect: :none,
      repeat: :harmless,
      memory: true,
      outcomes: ["ok"]

    alias MishkaAutomation.Test.AnswerDesk

    @impl Jido.Action
    def run(%{input: %{"input" => input}}, context) do
      AnswerDesk.tell({:at_desk, self(), input, context})
      said(to_string(input["title"] || input["thing"]))
    end

    defp said(title) do
      cond do
        title =~ "waits" -> wait()
        title =~ "raises" -> raise("The desk broke.")
        true -> {:ok, %{outcome: "ok", output: %{}}}
      end
    end

    defp wait do
      receive do
        :go -> {:ok, %{outcome: "ok", output: %{}}}
      end
    end
  end

  defmodule Steps do
    @moduledoc false
    def call(%{modules: modules} = data),
      do: {:reply, %{data | modules: modules ++ [MishkaAutomation.Test.AnswerDesk.Step]}}
  end

  defmodule Prices do
    @moduledoc "Describes `probe_shop:price:asked` as a shop would: a workflow may say another price."
    def call(%{events: events} = data) do
      asked = %{
        key: "probe_shop:price:asked",
        label: "Shop: a price is asked",
        fields: ["thing", "price", "site_id"],
        answer: {:key, :price}
      }

      {:reply, %{data | events: events ++ [asked]}}
    end
  end
end
