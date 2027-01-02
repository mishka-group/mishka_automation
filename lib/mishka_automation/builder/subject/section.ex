# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.Subject.Section do
  @moduledoc """
  A page, a layout, an error page or a component as what the assistant works on
  (`MishkaAutomation.Builder.Subject`), by the section of the page editor it is opened in.

  It is one the person may edit when they may open that section's editor
  (`MishkaCmsCore.Runtime.Authoring.Section.allowed?/2`) and read the record there, on their own site,
  a master on any. One that belongs to no site has no site to pay for a model, so nobody is asked on
  it. What the page editor's Audit says is on the page already, so an answer lists none of it.
  """
  @behaviour MishkaAutomation.Builder.Subject

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.{PageDetails, Pictures}
  alias MishkaCmsCore.Runtime.Authoring.Section

  @impl true
  def kinds, do: Section.names()

  @impl true
  def open(kind, id, person) do
    resource = Section.resource(kind)

    with true <- Section.allowed?(person, kind),
         {:ok, opts} <- Section.read_opts(resource, person),
         {:ok, record} <- Ash.get(resource, id, opts),
         {:site, %{site_id: "" <> site_id}} <- {:site, record},
         true <- person.site_id in [nil, site_id] do
      {:ok,
       %{
         kind: kind,
         id: record.id,
         site_id: site_id,
         name: name(record),
         project_id: nil,
         record: record
       }}
    else
      {:site, _of_no_site} ->
        {:error,
         gettext("This belongs to every site, and the assistant works on one site's own.")}

      _gone_or_refused ->
        {:error, gettext("This is not something you may change here.")}
    end
  end

  # What each of them is called: a page has a title, the rest a name.
  defp name(record) do
    [:title, :name, :slug]
    |> Enum.find_value(&(record |> Map.get(&1) |> text()))
    |> Kernel.||(record.id)
  end

  defp text(value) when value in [nil, ""], do: nil
  defp text(value) when is_binary(value), do: value
  defp text(_translated), do: nil

  @impl true
  def building, do: ["builder:document:apply", PageDetails.tool()]

  @impl true
  def finding, do: [Pictures.tool()]

  @impl true
  def anything?(_message), do: true

  @impl true
  def to_do(_message), do: []

  @impl true
  def says(:looked),
    do: gettext_noop("It read what is there, and sent no change yet.")

  def says(:asks), do: gettext_noop("Nothing was changed. What should be different, and where?")

  def says(:answered),
    do: gettext_noop("Nothing was changed. If you want something changed, say what.")

  def says(ready) when ready in [:mend, :ready],
    do:
      gettext_noop(
        "What it changed is in the editor. Look at it there: nobody else sees it until you publish."
      )

  def says(:stopped),
    do: gettext_noop("Nothing was changed. Ask for a part of it first, such as one section.")

  def says(:failed),
    do:
      gettext_noop(
        "Nothing was changed. Ask for a part of it, ask again later, or change it by hand."
      )
end
