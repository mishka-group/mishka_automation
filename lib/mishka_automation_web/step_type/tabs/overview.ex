# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.StepType.Tabs.Overview do
  @moduledoc """
  The Overview tab of One step type (#63): "What it is" (its key, risk class, shelf, the plugin it
  comes from, where it shows in the builder, then the `:fact` parts of other extensions), "What it
  hands to the next step" (its output as code) and "Its settings, in short" (the first four fields,
  with "Open the full form"). It reads nothing: everything comes from the record.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.StepType.Page.Record
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.StepType.Parts
  alias MishkaCmsCoreWeb.Live.Admin.{PageParts, RecordPage}

  @impl true
  def update(assigns, socket) do
    new_socket = assign(socket, record: assigns.record, context: assigns.context)
    {:ok, new_socket}
  end

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :rows, facts(assigns.record))

    ~H"""
    <div class="grid grid-cols-1 items-start gap-4 lg:grid-cols-12" data-testid="step-type-overview">
      <Parts.facts
        title={gettext("What it is")}
        sub={@record.summary}
        rows={@rows}
        class="lg:col-span-7"
        testid="step-type-facts"
      >
        <:extra>
          <PageParts.part
            :for={part <- @context[:facts] || []}
            part={part}
            id={"step-type-fact-" <> part.key}
            record={@record}
            context={@context}
          />
        </:extra>
      </Parts.facts>
      <Parts.code
        title={gettext("What it hands to the next step")}
        sub={gettext("A later step reads these by the output name of this step.")}
        code={@record.output}
        none={output_none(@record)}
        class="lg:col-span-5"
        testid="step-type-output"
      />
      <Components.card
        title={gettext("Its settings, in short")}
        sub={gettext("The full form is on the next tab.")}
        class="overflow-hidden lg:col-span-12"
        body_class="pt-3"
        testid="step-type-settings-short"
      >
        <:tools>
          <.link
            :if={!@record.missing? and @record.fields != []}
            patch={RecordPage.tab_path(Routes.step_type_path(@record.key), %{}, "form")}
            class="whitespace-nowrap text-xs font-extrabold text-[#4f4bcc] no-underline"
            data-testid="step-type-open-form"
          >
            {gettext("Open the full form")}
          </.link>
        </:tools>
        <.live_component
          :if={@record.fields != []}
          module={MishkaGervaz.Table.Web.Live}
          id={"step-type-fields-short-" <> @record.key}
          resource={MishkaAutomation.StepTypeField}
          view={:short}
          current_user={@context[:actor]}
          filters={%{step_type: @record.key, first: "4"}}
        />
        <Components.list_state
          :if={@record.fields == []}
          status={:empty}
          title={gettext("No form")}
          text={no_form(@record)}
        />
      </Components.card>
    </div>
    """
  end

  defp facts(record) do
    [
      %{key: "key", label: gettext("Key"), value: record.key, mono: true},
      %{
        key: "risk",
        label: gettext("Risk class"),
        value: Record.risk(record) || gettext("Unknown")
      },
      %{key: "shelf", label: gettext("Shelf"), value: record.shelf || gettext("None")},
      %{
        key: "plugin",
        label: gettext("Comes from the plugin"),
        value: plugin(record),
        mono: true
      },
      %{key: "builder", label: gettext("In the builder"), value: Record.in_builder(record)}
    ] ++ connection(record)
  end

  defp plugin(%Record{plugin: nil, key: key}) do
    case Parts.package(key) do
      nil -> gettext("Not installed")
      package -> plugin_link(%{id: package, label: gettext("Not installed")})
    end
  end

  defp plugin(%Record{plugin: app}), do: plugin_link(%{id: to_string(app), label: to_string(app)})

  attr(:id, :string, required: true)
  attr(:label, :string, required: true)

  defp plugin_link(assigns) do
    ~H"""
    <.link
      navigate={Routes.plugin_path(@id)}
      class="text-[#4f4bcc] underline decoration-[#d9d7d0] underline-offset-2"
      data-testid="step-type-plugin-link"
    >
      {@label}
    </.link>
    """
  end

  defp connection(%Record{fields: fields}) do
    case Enum.any?(fields, &(&1.name == :connection)) do
      true ->
        [
          %{
            key: "connection",
            label: gettext("Needs a connection"),
            value: connection_link(%{kinds: sent_kinds()})
          }
        ]

      false ->
        []
    end
  end

  defp sent_kinds do
    for info <- MishkaAutomation.Plugins.infos(:connection_kinds),
        MishkaAutomation.Plugins.values(info.module).sends?,
        do: info.label
  end

  attr(:kinds, :list, required: true)

  defp connection_link(assigns) do
    ~H"""
    <.link
      navigate={Routes.settings_path("connections")}
      class="text-[#4f4bcc] underline decoration-[#d9d7d0] underline-offset-2"
      data-testid="step-type-connection-link"
    >
      {gettext("One that is sent: %{kinds}", kinds: Enum.join(@kinds, ", "))}
    </.link>
    """
  end

  defp output_none(%Record{missing?: true}),
    do: gettext("Its plugin is not installed, so nothing says what it hands on.")

  defp output_none(_record), do: gettext("This step type does not say what it hands on.")

  defp no_form(%Record{missing?: true}),
    do: gettext("Its plugin is not installed, so there is no schema to build a form from.")

  defp no_form(_record), do: gettext("This step type has no settings.")
end
