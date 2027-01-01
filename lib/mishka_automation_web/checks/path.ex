# SPDX-FileCopyrightText: 2027 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.Path do
  @moduledoc """
  The six marks a lesson and a prompt go through on Checks and learning (#420), the same words for both: seen,
  proposed, tried on the examples, compared with today, a person's yes, watched.

  `lesson/2` and `version/1` say how far one came, `marks/1` draws it: a line of dots with a sentence on a row
  (`small`), or the six with their names in a drawer.

  ## Test ids

  `checks-path`, each `data-mark` with its `data-state` (`done`, `now`, `over` for left out, `stopped`, `ahead`).
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Learning.{Prompts, Trial}

  @type state :: :done | :now | :over | :stopped | :ahead
  @type t :: [{atom(), state()}]

  @marks [:seen, :proposed, :tried, :compared, :yes, :watched]

  @doc """
  How far a lesson came that stands on `tab`, with what its trial found (nil when it had none).

      iex> MishkaAutomationWeb.Checks.Path.lesson(:proposed, nil)
      [seen: :done, proposed: :done, tried: :over, compared: :over, yes: :now, watched: :ahead]
      iex> MishkaAutomationWeb.Checks.Path.lesson(:retired, nil)[:watched]
      :stopped
  """
  @spec lesson(atom(), Trial.found() | nil) :: t()
  def lesson(tab, tried) do
    {asked, compared} = trial(tried)
    {yes, watched} = decided(tab, asked)
    Enum.zip(@marks, [:done, :done, asked, compared, yes, watched])
  end

  defp trial(nil), do: {:over, :over}
  defp trial(%{line: nil}), do: {:now, :ahead}
  defp trial(%{compared?: false}), do: {:stopped, :over}
  defp trial(_found), do: {:done, :done}

  defp decided(:proposed, :now), do: {:ahead, :ahead}
  defp decided(:proposed, _tried), do: {:now, :ahead}
  defp decided(:active, _tried), do: {:done, :now}
  defp decided(:retired, _tried), do: {:done, :stopped}

  @doc "How far a version of a prompt came: compared is beside the live one, in shadow or on a share of the runs."
  @spec version(Prompts.t()) :: t()
  def version(%{state: state} = version) do
    Enum.zip(@marks, [
      :done,
      :done,
      tried(state, is_map(version.evals)),
      compared(version),
      published(state),
      watched(state)
    ])
  end

  defp tried(:examples, _asked?), do: :now
  defp tried(:stopped, _asked?), do: :stopped
  defp tried(_state, true), do: :done
  defp tried(:draft, false), do: :ahead
  defp tried(_further, false), do: :over

  defp compared(%{state: state}) when state in [:shadow, :share], do: :now
  defp compared(%{state: :taken_back}), do: :stopped
  defp compared(%{shadow: %{compared: of}}) when of > 0, do: :done
  defp compared(%{share: %{version_id: id}}) when is_binary(id), do: :done
  defp compared(%{state: state}) when state in [:live, :replaced], do: :over
  defp compared(_not_yet), do: :ahead

  defp published(state) when state in [:live, :replaced], do: :done
  defp published(_state), do: :ahead

  defp watched(:live), do: :now
  defp watched(:replaced), do: :done
  defp watched(_state), do: :ahead

  attr(:path, :list, required: true, doc: "what `lesson/2` or `version/1` said")
  attr(:small, :boolean, default: false)

  @doc "Draws the six marks."
  def marks(assigns) do
    assigns = assign(assigns, :at, at(assigns.path))

    ~H"""
    <span :if={@small} class="flex items-center gap-2" data-testid="checks-path">
      <span class="flex items-center gap-[3px]" aria-hidden="true">
        <span
          :for={{mark, state} <- @path}
          class={["size-[7px] rounded-full border", dot(state)]}
          data-mark={mark}
          data-state={state}
        ></span>
      </span>
      <span class="text-[11.5px] font-semibold text-[#5c5a54]">{@at}</span>
    </span>
    <ol
      :if={!@small}
      class="m-0 flex list-none flex-col gap-1.5 p-0 text-[12.5px] font-medium text-[#3a382f]"
      data-testid="checks-path"
    >
      <li
        :for={{mark, state} <- @path}
        class="flex items-center gap-2.5"
        data-mark={mark}
        data-state={state}
      >
        <span class={["size-[11px] flex-none rounded-full border-2", dot(state)]}></span>
        <span class={["flex-auto", state == :now && "font-bold text-[#17161a]"]}>{name(mark)}</span>
        <span class="flex-none text-[11.5px] text-[#6f6d68]">{word(state)}</span>
      </li>
    </ol>
    """
  end

  # The one it stands at: where it was stopped or is now, else the last it reached.
  defp at(path) do
    {mark, state} =
      Enum.find(path, &(elem(&1, 1) == :stopped)) ||
        Enum.find(path, &(elem(&1, 1) == :now)) ||
        path |> Enum.reverse() |> Enum.find(&(elem(&1, 1) == :done))

    "#{name(mark)}: #{word(state)}"
  end

  defp dot(:done), do: "border-[#1f9d6b] bg-[#1f9d6b]"
  defp dot(:now), do: "border-[#5b57d6] bg-[#5b57d6]"
  defp dot(:stopped), do: "border-[#c8546d] bg-[#c8546d]"
  defp dot(:over), do: "border-dashed border-[#b9b6ad] bg-white"
  defp dot(:ahead), do: "border-[#d6d3cb] bg-white"

  defp name(:seen), do: gettext("Seen")
  defp name(:proposed), do: gettext("Proposed")
  defp name(:tried), do: gettext("Tried on the examples")
  defp name(:compared), do: gettext("Compared with today")
  defp name(:yes), do: gettext("A person's yes")
  defp name(:watched), do: gettext("Watched")

  defp word(:done), do: gettext("done")
  defp word(:now), do: gettext("now")
  defp word(:over), do: gettext("left out")
  defp word(:stopped), do: gettext("stopped")
  defp word(:ahead), do: gettext("not yet")
end
