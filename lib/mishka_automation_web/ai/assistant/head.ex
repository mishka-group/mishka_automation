# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AI.Assistant.Head do
  @moduledoc """
  What stands over the talk in the Assistant tab (`MishkaAutomationWeb.AI.AssistantTab`): who answers
  and what it works on, how many of its answers changed the document and whether that is saved, and
  the advanced settings, closed until they are pressed: the model that answers, where it is set for who may
  set it, and Clear the talk. Up to 760 pixels of height the paddings are smaller; under 640, and on a
  phone, the revisions and the settings share a row, so the talk keeps its room.
  """
  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.AI.Assistant.Talk
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilderWeb.Live.Panels
  alias Phoenix.LiveView.JS

  attr(:id, :string, required: true)
  attr(:editor, :string, required: true, doc: "what is open, `Open.document/1`'s kind")
  attr(:page?, :boolean, required: true)

  attr(:standing, :any,
    required: true,
    doc: "`MishkaAutomation.AI.Assistant.standing/1`'s, nil until it is read"
  )

  attr(:revisions, :integer, required: true, doc: "how many answers changed the document")
  attr(:saved, :atom, required: true, doc: "`Open.saved/1`'s")
  attr(:may_set?, :boolean, required: true, doc: "whether the person may pick the model")
  attr(:clearable?, :boolean, required: true)
  attr(:clears?, :boolean, required: true, doc: "whether Clear was pressed and asks first")
  attr(:target, :any, required: true)

  @doc "The head of the tab."
  def head(assigns) do
    ~H"""
    <div class="flex-none border-b border-(--pb-divider) px-3.5 pb-2.5 pt-3.5 [@media(max-height:760px)]:pb-2 [@media(max-height:760px)]:pt-2.5">
      <div class="flex items-center gap-[9px]" data-testid="assistant-head">
        <span class="grid size-7 flex-none place-items-center rounded-[9px] bg-[linear-gradient(140deg,var(--pb-focus-from),var(--pb-focus))] text-(--pb-on-signal)">
          <Panels.icon name={:bolt} size={15} />
        </span>
        <div class="min-w-0">
          <h3 class="m-0 text-[13px] font-bold leading-[1.3] text-(--pb-ink)">
            {gettext("AI Assistant")}
          </h3>
          <p class="truncate text-[11px] font-medium text-(--pb-text-muted)">
            {works_on(model(@standing), @editor, @page?)}
          </p>
        </div>
      </div>

      <div
        :if={@standing}
        class="mt-[11px] flex flex-col gap-[7px] [@media(max-height:760px)]:mt-2 [@media(max-height:760px)]:gap-[5px] [@media(max-height:639px)_or_(max-width:767px)]:flex-row"
      >
        <div
          data-testid="assistant-revisions"
          class="flex items-center gap-2 rounded-[10px] border border-(--pb-divider) bg-(--pb-subtle) px-[9px] py-[7px] text-(--pb-text-muted) [@media(max-height:760px)]:py-[5px] [@media(max-height:639px)_or_(max-width:767px)]:min-w-0 [@media(max-height:639px)_or_(max-width:767px)]:flex-1"
        >
          <Panels.icon name={:history} size={13} class="flex-none text-(--pb-focus)" />
          <span class="min-w-0 flex-auto truncate text-[11.5px] font-bold text-(--pb-text-2)">
            {gettext(
              ".input {$count :number}\n.match $count\none {{{$count} revision}}\n* {{{$count} revisions}}",
              count: @revisions
            )}
          </span>
          <span class="text-[10.5px] font-semibold [@media(max-height:639px)_or_(max-width:767px)]:hidden">
            {saved(@saved)}
          </span>
        </div>

        <button
          id={@id <> "-advanced"}
          type="button"
          phx-click={toggle(@id)}
          aria-expanded="false"
          aria-controls={@id <> "-advanced-body"}
          data-testid="assistant-advanced"
          class="group flex w-full items-center gap-2 rounded-[10px] border border-(--pb-focus-line) bg-(--pb-focus-soft-4) px-[9px] py-[7px] text-(--pb-text-muted) [@media(max-height:760px)]:py-[5px] hover:bg-(--pb-focus-soft) max-md:min-h-11 [@media(max-height:639px)_or_(max-width:767px)]:w-auto"
        >
          <Panels.icon name={:link} size={13} class="flex-none text-(--pb-focus)" />
          <span class="min-w-0 flex-1 truncate text-start text-[10.5px] font-bold uppercase tracking-[0.05em] [@media(max-height:639px)_or_(max-width:767px)]:sr-only">
            {gettext("Advanced settings")}
          </span>
          <span
            data-testid="assistant-connected"
            data-state={if model?(@standing), do: "connected", else: "missing"}
            class={[
              "flex-none rounded-[6px] px-2 py-0.5 text-[10.5px] font-bold",
              if(model?(@standing),
                do: "bg-(--pb-success-soft) text-(--pb-success)",
                else: "bg-(--pb-warning-soft-3) text-(--pb-warning)"
              )
            ]}
          >
            {connected(@standing)}
          </span>
          <Panels.icon
            name={:chevron}
            size={12}
            class="flex-none rotate-90 group-aria-expanded:-rotate-90"
          />
        </button>
      </div>

      <div
        :if={@standing}
        id={@id <> "-advanced-body"}
        class="mt-1.5 hidden rounded-[11px] border border-(--pb-focus-hover) bg-(--pb-focus-soft-4) px-[11px] py-2.5 text-[11px] font-medium leading-[1.5] text-(--pb-text-3)"
      >
        <div :if={model?(@standing)} data-testid="assistant-model">
          <p class="flex items-center gap-[7px] text-[11.5px] font-bold text-(--pb-text-2)">
            <span class="size-1.5 flex-none rounded-full bg-(--pb-success-solid)" />
            <span class="min-w-0 break-words">
              {model(@standing) || gettext("The model of this site")}
            </span>
          </p>
          <p class="mt-1">
            {if @may_set?,
              do: gettext("The model this site uses for the assistant."),
              else:
                gettext(
                  "The model this site uses for the assistant. Who may change Automation's settings can pick another."
                )}
          </p>
          <.link
            :if={@may_set?}
            navigate={Routes.settings_path("models")}
            data-testid="assistant-model-set"
            class={[Talk.link_class(), "mt-1.5"]}
          >
            {gettext("Pick another model")}
          </.link>
        </div>
        <p class={if model?(@standing), do: "mt-2"}>
          {gettext("Each change it makes can be taken back, and nothing goes live until you publish.")}
        </p>
        <div :if={@clearable?} class="mt-2 border-t border-(--pb-focus-hover) pt-2">
          <Talk.clear sure?={@clears?} page?={@page?} target={@target} />
        </div>
      </div>
    </div>
    """
  end

  defp saved(:saved), do: gettext("autosaved")
  defp saved(:waits), do: gettext("not saved yet")
  defp saved(:none), do: gettext("saves by itself")

  defp toggle(id) do
    [to: "##{id}-advanced-body"]
    |> JS.toggle()
    |> JS.toggle_attribute({"aria-expanded", "true", "false"}, to: "##{id}-advanced")
  end

  defp model({:ok, model}), do: model
  defp model(_none), do: nil

  defp model?({:ok, _model}), do: true
  defp model?(_none), do: false

  defp connected({:ok, _model}), do: gettext("Connected")
  defp connected({:error, :no_model, _sentence}), do: gettext("No model yet")
  defp connected({:error, :step_off, _sentence}), do: gettext("Turned off")
  defp connected({:error, _why, _sentence}), do: gettext("Not available")

  defp works_on(nil, _editor, false), do: gettext("Works on this workflow")

  defp works_on(model, _editor, false),
    do: gettext("{$model} · works on this workflow", model: model)

  defp works_on(nil, editor, true), do: edits(editor)

  defp works_on(model, editor, true),
    do: gettext("{$model} · {$edits}", model: model, edits: edits(editor))

  defp edits("page"), do: gettext("edits this page")
  defp edits("layout"), do: gettext("edits this layout")
  defp edits("component"), do: gettext("edits this component")
  defp edits("error-page"), do: gettext("edits this error page")
  defp edits(_other), do: gettext("edits what is open here")
end
