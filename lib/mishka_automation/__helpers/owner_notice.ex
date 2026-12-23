# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Helpers.OwnerNotice do
  @moduledoc """
  One notice to a workflow's owner about its runs or its starts, in their bell through the core's
  `MishkaCmsCore.Notify.deliver/2`, and by email too when the workflow says so.

  The workflow's `tell_owner` says how: `:admin` the bell alone, `:email` the bell and an email to
  the owner (`MishkaCmsCore.Mail.deliver/2`, through the site's own provider), `:chat` the bell
  until chat channels come. The email follows the core's own choice, as the bell's does: none when
  the site turned the type off (`MishkaCmsCore.Notify.setting_key/1`, a switch on the Settings
  page, `MishkaAutomation.Hooks.NoticeSettings`) or the owner turned it off for themselves
  (`MishkaCmsCore.Notify.user_setting_key/1`). One query, for the owner's address, when the email
  goes.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Helpers.Email
  alias MishkaCmsCore.{Mail, Notify, Settings}
  alias MishkaCmsCore.Runtime.States.SiteState

  @source "mishka_automation"

  @typedoc """
  The notice: its `type`, its `title` (a message id), its `body` as it is stored, `severity`,
  `icon`, the page it opens (`link`, with the email's button `open`), the bell's `metadata`, and
  the email's `purpose` and what it is `about`. `key` makes the email one of its kind; the row it
  is about when not given.
  """
  @type t :: %{
          required(:type) => String.t(),
          required(:title) => String.t(),
          required(:body) => String.t(),
          required(:severity) => atom(),
          required(:icon) => String.t(),
          required(:link) => String.t(),
          required(:open) => String.t(),
          required(:metadata) => map(),
          required(:purpose) => String.t(),
          required(:about) => {module(), String.t()},
          optional(:key) => String.t()
        }

  @doc """
  Tells the owner of `workflow` (its `site_id`, `owner_id` and `tell_owner`), and answers whether
  an email was handed over too. A workflow with no owner tells nobody.
  """
  @spec send(map(), t()) :: boolean()
  def send(%{owner_id: owner_id} = workflow, notice) when is_binary(owner_id) do
    notice
    |> Map.take([:type, :title, :body, :severity, :icon, :link, :metadata])
    |> Map.put(:source, @source)
    |> Notify.deliver(user: owner_id, site_id: workflow.site_id)

    email(workflow.tell_owner, workflow, notice)
  end

  def send(_workflow, _notice), do: false

  defp email(:email, %{owner_id: owner_id, site_id: site_id}, notice) do
    with true <- Settings.get(Notify.setting_key(notice.type), true, site_id),
         true <- Settings.get_user(Notify.user_setting_key(notice.type), owner_id, true),
         {:ok, %{email: address}} <-
           Ash.get(MishkaCmsCore.Accounts.User, owner_id, authorize?: false) do
      {_resource, id} = notice.about
      link = Email.address(SiteState.get(site_id), notice.link)

      site_id
      |> Mail.email(
        to: to_string(address),
        subject: Gettext.gettext(MishkaCmsCore.Gettext, notice.title),
        html: Email.html(notice.body, link, notice.open),
        text: Email.text(notice.body, link, notice.open)
      )
      |> Mail.deliver(
        site_id: site_id,
        purpose: notice.purpose,
        idempotency_key: "#{notice.purpose}/#{notice[:key] || id}",
        about: notice.about
      )

      true
    else
      _no_email -> false
    end
  end

  defp email(_admin_or_chat, _workflow, _notice), do: false
end
