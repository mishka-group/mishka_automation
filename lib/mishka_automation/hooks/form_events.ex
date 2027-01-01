# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.FormEvents do
  @moduledoc """
  Automation's plugin on its own `"automation:trigger_events"`: what the core's
  `page:form:submitted` hands a run, so a person and an agent that start a workflow on a form of a
  page, such as the contact form, find it by its words and read what the visitor typed under
  `input.values`, each under its field's name (`{{input.values.email}}`). `input.form` is the form's
  name and `input.page` the id of its page: the event is of every form of the site. A step that reads any other field is an error of the
  Audit (`input_field`). What a visitor typed is words from outside (`MishkaAutomation.Guard.Words`).
  """

  use MishkaInstaller.Event.Hook, event: "automation:trigger_events", initial: %{priority: 50}

  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def call(%{events: events} = data) do
    submitted = %{
      key: "page:form:submitted",
      label: gettext("Any form on a page is sent"),
      fields: ["values", "form", "page"],
      words: :outside
    }

    {:reply, %{data | events: events ++ [submitted]}}
  end
end
