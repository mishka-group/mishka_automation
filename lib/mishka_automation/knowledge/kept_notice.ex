# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.KeptNotice do
  @moduledoc """
  What the owner of a note hears when an agent, a workflow or a check wanted it to go wider and it
  stayed theirs alone (`MishkaAutomation.Resources.Changes.KnowledgeNoteSave.open_for/3`): only they
  ask to share a note of their own, and the notice opens the place on its page where they do.

  One notice for a note, however often it comes to this, in the bell
  (`automation:knowledge:kept`, a switch on Settings, `MishkaAutomation.Hooks.NoticeSettings`). It is
  sent in the caller's transaction, so a note that was not kept tells nobody.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Notify
  alias MishkaCmsCore.Notify.Notification

  @notice "automation:knowledge:kept"

  @doc ~s(The notice's type: `"automation:knowledge:kept"`.)
  @spec notice() :: String.t()
  def notice, do: @notice

  @doc "Tells the owner of `note` that it is theirs alone and how to ask, unless they heard it before."
  @spec tell(map()) :: :ok
  def tell(%{owner_id: owner_id} = note) when is_binary(owner_id) do
    link = Routes.knowledge_note_path(note.id, "sharing")
    if told?(note, link), do: :ok, else: deliver(note, link)
  end

  defp told?(%{owner_id: owner_id, site_id: site_id}, link) do
    Notification
    |> Ash.Query.filter(user_id == ^owner_id and type == ^@notice and link == ^link)
    |> Ash.exists?(tenant: site_id, authorize?: false)
  end

  defp deliver(note, link) do
    {title, body} = words(note)

    Notify.deliver(
      %{
        type: @notice,
        title: title,
        body: body,
        icon: "hero-lock-closed",
        severity: :info,
        link: link,
        source: "mishka_automation",
        metadata: %{"note_id" => note.id}
      },
      user: note.owner_id,
      site_id: note.site_id
    )

    :ok
  end

  defp words(%{state: :needs_approval, title: title}),
    do:
      {gettext_noop("Your note waits for you"),
       plain(
         "default",
         gettext_noop(
           "\"{$title}\" was kept to yourself, and no search finds it yet. Pick Only me, or ask to share it wider if others should read it."
         ),
         title: title
       )}

  defp words(%{title: title}),
    do:
      {gettext_noop("Your note was kept to yourself"),
       plain(
         "default",
         gettext_noop("\"{$title}\": ask to share it wider if others should read it."),
         title: title
       )}
end
