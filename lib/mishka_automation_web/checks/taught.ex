# SPDX-FileCopyrightText: 2027 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.Taught do
  @moduledoc """
  What a repaired check led to (#423), one line a check, on the record of its step in One run and under the fix rounds
  of a coding task: the lesson that was proposed, with the way to it, or why there is none
  (`MishkaAutomation.LessonReview`).

  A lesson opens on Checks and learning, on the tab it stands; a dismissed one, and one the reader may not see there,
  leads nowhere. Nothing is drawn for work that repaired nothing.

  ## Test ids

  `taught`, each `taught-line` (with `data-came`), `taught-lesson`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Learning.Basis
  alias MishkaAutomation.LessonReview
  alias MishkaAutomationWeb.Checks.Section
  alias MishkaAutomationWeb.{Components, Routes}

  @most 20

  @typedoc "One line: the review, and the lesson it led to when the reader may open it."
  @type line :: %{review: LessonReview.t(), lesson: Basis.lesson() | nil}

  @doc "The lines of a step of a run or of a coding task, the oldest first, as `actor` may read them. Two queries at most."
  @spec read(%{optional(:run_id | :step_id | :task_id) => String.t()}, map()) :: [line()]
  def read(of, actor) do
    reviews = Basis.reviews(of, actor, limit: @most).results
    lessons = reviews |> lesson_ids() |> Basis.lessons(actor)
    reviews |> Enum.reverse() |> Enum.map(&%{review: &1, lesson: lessons[&1.note_id]})
  end

  defp lesson_ids(reviews), do: for(%{note_id: "" <> id} <- reviews, uniq: true, do: id)

  attr(:lines, :list, required: true, doc: "what `read/2` answered")
  attr(:class, :string, default: nil)

  @doc "The lines, see the moduledoc."
  def lines(%{lines: []} = assigns), do: ~H""

  def lines(assigns) do
    ~H"""
    <ul class={["m-0 flex list-none flex-col gap-1.5 p-0", @class]} data-testid="taught">
      <li
        :for={%{review: review, lesson: lesson} <- @lines}
        class="flex items-start gap-2 text-[12px] font-medium leading-[1.5] text-[#5c5a54] [overflow-wrap:anywhere]"
        data-testid="taught-line"
        data-came={review.came || review.state}
      >
        <Components.glyph name="book" size={13} class="mt-[3px] flex-none text-[#8a8780]" />
        <span class="min-w-0">
          <b class="font-bold text-[#17161a]">{review.check_name || review.check}</b>
          {said(review)}
          <.link
            :if={path = way(lesson)}
            navigate={path}
            class="font-bold text-[#4f4bcc]"
            data-testid="taught-lesson"
          >
            {gettext("Open the lesson")}
          </.link>
        </span>
      </li>
    </ul>
    """
  end

  @doc "What came of `review`, in a sentence or two."
  @spec said(LessonReview.t()) :: String.t()
  def said(%{state: :asked}),
    do: gettext("The lesson writer reads what was repaired.")

  def said(%{state: :skipped} = review),
    do: with_why(gettext("No lesson was asked for."), review)

  def said(%{came: :new}), do: gettext("A lesson was proposed.")

  def said(%{came: :replaces}),
    do: gettext("A lesson was proposed that would take the place of another one.")

  def said(%{came: :same}), do: gettext("A lesson there is says this already.")

  def said(%{came: :dropped} = review),
    do: with_why(gettext("The lesson could not be kept."), review)

  def said(review), do: with_why(gettext("There was nothing to learn."), review)

  defp with_why(sentence, %{why: why}) when why in [nil, ""], do: sentence
  defp with_why(sentence, %{why: why}), do: sentence <> " " <> why

  @doc "The way to `lesson` on the tab it stands, nil for none."
  @spec way(Basis.lesson() | nil) :: String.t() | nil
  def way(%{id: id, tab: tab}) when is_atom(tab) and not is_nil(tab),
    do: Routes.checks_tab_path("lessons", %{"lessons" => Atom.to_string(tab), "lesson" => id})

  def way(_none), do: nil

  @doc "`way/1` from another tab of Checks and learning, whose `context` keeps the site it is kept to."
  @spec way(Basis.lesson() | nil, map()) :: String.t() | nil
  def way(%{id: id, tab: tab}, context) when is_atom(tab) and not is_nil(tab),
    do: Section.tab_path(context, "lessons", %{"lessons" => Atom.to_string(tab), "lesson" => id})

  def way(_none, _context), do: nil
end
