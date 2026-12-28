# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.ChangesTab do
  @moduledoc """
  The Changes tab of a coding task's page (#70, design board Task): the files its agent handed in last,
  and the change of the one that is picked (`?file=`). It shows exactly what the checks run on.

  A task with no repository says so instead (`job-no-repository`).

  ## Test ids

  `job-files`, `job-files-sub`, `job-file` (with `aria-current`), `job-no-files`, `job-diff`, `job-diff-line`
  (with `data-kind`), `job-diff-more`, `job-diff-copy`, `job-diff-download`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Coding.{ChecksWords, Parts}
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.LivePage

  @most 200

  @doc "The tab."
  def tab(%{record: %{repository: nil}} = assigns), do: Parts.no_repository(assigns)

  def tab(assigns) do
    %{round: round, file: file, diff: diff} = assigns.context
    files = (round && round.files) || []

    assigns =
      assign(assigns,
        round: round,
        diff: diff,
        files: files |> Enum.take(@most) |> Enum.with_index(),
        hidden: max(length(files) - @most, 0),
        picked: file,
        path: get_in(files, [Access.at(file), "path"])
      )

    ~H"""
    <div class="grid grid-cols-[minmax(0,1fr)_minmax(0,1.7fr)] items-start gap-4 max-[980px]:grid-cols-1">
      <div class="min-w-0">
        <Components.block title={gettext("Files")} sub={ChecksWords.files(@round)} testid="job-files">
          <nav
            :if={@files != []}
            aria-label={gettext("Changed files")}
            class="max-h-[560px] overflow-y-auto"
          >
            <.link
              :for={{file, index} <- @files}
              patch={Routes.coding_job_path(@record.id, "changes") <> "&file=#{index}"}
              aria-current={index == @picked && "true"}
              class={[
                "mk-row flex items-center gap-2.5 border-0 border-t border-l-[3px] border-solid border-t-[#f0efea] px-[18px] py-2.5 no-underline",
                (index == @picked && "border-l-[#5b57d6] bg-[#faf9ff]") ||
                  "border-l-transparent bg-white"
              ]}
              data-testid="job-file"
            >
              <span class={[
                Components.mono_font(),
                "min-w-0 flex-auto text-[11.5px] text-[#17161a] [overflow-wrap:anywhere]"
              ]}>
                {file["path"]}
              </span>
              <span class={[Components.mono_font(), "flex-none text-[11px] text-[#177a53]"]}>
                +{Localized.number(file["added"])}
              </span>
              <span class={[Components.mono_font(), "flex-none text-[11px] text-[#a23a52]"]}>
                −{Localized.number(file["removed"])}
              </span>
            </.link>
            <p
              :if={@hidden > 0}
              class="m-0 border-t border-[#f0efea] px-5 py-2.5 text-xs text-[#6f6d68]"
            >
              {gettext("{$count} more files are in the whole diff.", count: @hidden)}
            </p>
          </nav>
          <div
            :if={@files == []}
            class="flex flex-col items-center gap-1.5 border-t border-[#f0efea] px-5 py-[26px] text-center"
            data-testid="job-no-files"
          >
            <p class="m-0 text-[13.5px] font-bold text-[#17161a]">
              {gettext("No file was changed yet")}
            </p>
            <p class="m-0 max-w-[380px] text-xs font-medium text-[#6f6d68]">
              {gettext(
                "The agent reproduces the bug first. Its changes show here when it hands them in."
              )}
            </p>
          </div>
        </Components.block>
      </div>

      <div class="min-w-0">
        <Components.block
          title={gettext("The change")}
          sub={@path || gettext("The change shows here")}
          testid="job-diff"
        >
          <:actions>
            <Components.action_button
              :if={@diff && @diff.whole}
              icon="copy"
              phx-click={LivePage.copy(@diff.whole)}
              data-testid="job-diff-copy"
            >
              {gettext("Copy the diff")}
            </Components.action_button>
            <Components.action_button
              :if={@diff}
              icon="download"
              href={Routes.coding_patch_path(@round.id)}
              data-testid="job-diff-download"
            >
              {gettext("Download it")}
            </Components.action_button>
          </:actions>
          <Components.dark_block class={[
            "flex max-h-[640px] min-h-[220px] flex-col gap-1 overflow-y-auto px-4 pt-3.5 pb-4 text-[11px] leading-[1.5] text-white",
            Components.mono_font()
          ]}>
            <div :if={is_nil(@diff)} class="text-[#a8a5a0]">
              {gettext("No file was changed yet")}
            </div>
            <div
              :for={line <- (@diff && @diff.lines) || []}
              class="flex gap-3"
              data-testid="job-diff-line"
              data-kind={line.kind}
            >
              <span class="w-10 flex-none text-[#a8a5a0]">{line.mark}</span>
              <span
                class={[
                  "min-w-0 flex-auto whitespace-pre-wrap [overflow-wrap:anywhere]",
                  ink(line.kind)
                ]}
                phx-no-format
              >{line.text}</span>
            </div>
            <div :if={@diff && @diff.more > 0} class="pt-2 text-[#f0b453]" data-testid="job-diff-more">
              {gettext("{$count} more lines are in the whole diff.", count: @diff.more)}
            </div>
          </Components.dark_block>
        </Components.block>
      </div>
    </div>
    """
  end

  defp ink(:added), do: "text-[#4fd39f]"
  defp ink(:removed), do: "text-[#f08aa0]"
  defp ink(:hunk), do: "text-[#a5a1ff]"
  defp ink(:commit), do: "font-bold text-white"
  defp ink(:same), do: "text-[#c9c7d1]"
end
