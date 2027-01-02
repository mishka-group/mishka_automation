# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.PageEditor do
  @moduledoc """
  The suite "Page assistant" of a site (`automation.page_editor`, #412): a person says what they want in the page
  editor, and the page or its draft holds it, nothing else changed, and Undo gives the page before back. A
  question, a picture the library does not have and a wish to publish change nothing.

  Each try is a message to the real assistant (`MishkaAutomation.AI.Evals.Wish`) on an inactive page made for it
  (`MishkaAutomation.AI.Evals.TrialPage`), which is gone after the try with its talk. It acts as the suite's
  reader, who has to be one who may change pages.

  An example's `input` is `%{"text" => "…", "page" => "<main>…</main>"}`, with an empty page when `"page"` is left
  out. Its outcome's `data`:

    * `state`, how the answer ended (`done`, `asks`, `stopped`), `text`, what the assistant wrote, and `changed`,
      how many changes landed;
    * `page`, the markup of the page, and `title`, the one in its draft; nothing when it has no draft;
    * `undone`, whether Undo gave the first page back; nothing when the page was not changed.
  """

  use MishkaAutomation.Evals.Subject,
    key: "automation.page_editor",
    label: "Page assistant",
    summary: "Tells the assistant a wish about a page and reads the page it leaves.",
    part: :builder,
    work: "wishes",
    tries: 2,
    seconds: 240,
    at_once: 2

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.AI.Assistant
  alias MishkaAutomation.AI.Evals.{Small, TrialPage, Wish}
  alias MishkaAutomation.AI.Skill.EditingPage
  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaCmsCore.Runtime.Authoring.Section

  @kind "page"

  @impl true
  def suite,
    do: %{
      runs_on: :hand,
      # A wish may cost all a message may, at each of its tries, and the others need room beside it.
      cap: Decimal.new(1),
      name: gettext("Page assistant"),
      proves: gettext("A wish becomes the right change of a page, and Undo takes it back.")
    }

  @impl true
  defdelegate unready(site_ids), to: Small

  @impl true
  defdelegate remedy(suite), to: Small

  @impl true
  def prepare(%{site_id: site_id} = suite, _asked) do
    with {:ok, %{reader: reader}} <- Small.standing(suite),
         {:may, true} <- {:may, Section.allowed?(reader, @kind)},
         {:ok, model} <- Wish.model(site_id) do
      :ok = TrialPage.sweep(site_id)

      {:ok,
       %{
         state: %{site_id: site_id, reader: reader, name: suite.name},
         version: {model, Wish.asked(site_id, @kind), EditingPage.module_info(:md5)},
         reader_id: reader.id,
         model: model
       }}
    else
      {:may, false} -> {:error, said(gettext_noop("The person it acts as may not change pages."))}
      refused -> refused
    end
  end

  @impl true
  def rehearsed(suite, _asked), do: {:ok, %{site_id: suite.site_id}}

  @impl true
  def worst(_example, %{site_id: site_id}),
    do: site_id |> SiteLimits.assistant_cost() |> Decimal.from_float()

  @impl true
  def outcome(%{input: input}, %{site_id: site_id, reader: reader} = state) do
    case TrialPage.open(site_id, Wish.name(state.name), input["page"] || "", reader) do
      {:ok, page} ->
        before = TrialPage.heex(page)

        try do
          Wish.tried(page, input["text"], reader, &left(&1, page, before, reader))
        after
          Assistant.clear(page, reader)
          TrialPage.close(page, site_id)
        end

      {:error, _error} ->
        {:stop, said(gettext_noop("The page could not be made ready for its trials."))}
    end
  end

  defp left(message, page, before, reader),
    do: %{
      "page" => TrialPage.heex(page),
      "title" => TrialPage.title(page, reader),
      "undone" =>
        Wish.undone(message, fn -> TrialPage.undo(page) end, fn ->
          TrialPage.heex(page) == before
        end)
    }

  @impl true
  def input(input, _context), do: Wish.input(input, ["page"])

  @impl true
  def asks(%{"text" => text}), do: text

  # Kept as data, so formatted with no bidi marks (`MishkaCmsCore.Localized.plain/3`).
  defp said(sentence), do: plain("default", sentence, [])
end
