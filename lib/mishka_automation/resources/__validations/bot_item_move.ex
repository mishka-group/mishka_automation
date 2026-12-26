# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.BotItemMove do
  @moduledoc """
  Whether a person may do this with an item of a mailbox now (#58): it stands where `to:` can take it from
  (`MishkaAutomation.Bots.Mail.may/1`), its bot is not archived when it goes back to a bot, a bot it is given to is another
  of the same team that it did not come through, a team it is sent on to is another of the site with a lead, a part is not opened again without its item, and a time it comes
  back at is ahead.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.{Bot, BotTeam}
  alias MishkaAutomation.Bots.Mail

  require Ash.Query

  @impl true
  def validate(%{data: item} = changeset, opts, _context) do
    case item.state in Mail.may(opts[:to]) do
      true ->
        fits(opts[:to], changeset)

      false ->
        {:error, field: :base, message: gettext("Something else happened to it meanwhile.")}
    end
  end

  defp fits(:give, %{data: item} = changeset) do
    to = Changeset.get_attribute(changeset, :bot_id)

    cond do
      is_nil(item.team_id) ->
        refused(:bot_id, gettext("This bot is in no team, so there is nobody to give it to."))

      to == item.bot_id ->
        refused(:bot_id, gettext("Pick another bot."))

      to in item.through ->
        refused(:bot_id, gettext("It came through this bot, so it does not go back to it."))

      here?(to, item, team_id: item.team_id) ->
        :ok

      true ->
        refused(:bot_id, gettext("Pick a bot of this team."))
    end
  end

  defp fits(:send_on, %{data: %{parent_id: id}}) when is_binary(id),
    do: refused(:team_id, gettext("This is a part of another item. Send that one on."))

  defp fits(:send_on, %{data: item} = changeset) do
    case team(Changeset.get_attribute(changeset, :team_id), item.site_id) do
      nil ->
        refused(:team_id, gettext("Pick a team of this site."))

      %{id: id} when id == item.team_id ->
        refused(:team_id, gettext("Pick another team."))

      %{lead: %{archived_at: nil}} ->
        :ok

      _nobody_reads_its_mail ->
        refused(:team_id, gettext("This team has no lead yet, so nobody would read it."))
    end
  end

  defp fits(:reopen, %{data: %{parent_id: id}}) when is_binary(id),
    do: refused(:base, gettext("This is a part of another item. Open that one again."))

  defp fits(:reopen, %{data: item}) do
    case here?(item.bot_id, item, []) do
      true -> :ok
      false -> refused(:base, gettext("Its bot is archived. Restore it first."))
    end
  end

  defp fits(:later, changeset) do
    case Changeset.get_attribute(changeset, :not_before) do
      nil -> :ok
      at -> ahead(DateTime.after?(at, DateTime.utc_now()))
    end
  end

  defp fits(_answer_or_close, _changeset), do: :ok

  defp team(id, site_id) do
    BotTeam
    |> Ash.Query.filter(id == ^id and is_nil(archived_at))
    |> Ash.Query.load(:lead)
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  defp ahead(true), do: :ok
  defp ahead(false), do: refused(:not_before, gettext("Pick a time ahead."))

  defp here?(bot_id, item, where) do
    Bot
    |> Ash.Query.filter(id == ^bot_id and is_nil(archived_at))
    |> Ash.Query.filter(^where)
    |> Ash.exists?(tenant: item.site_id, authorize?: false)
  end

  defp refused(field, sentence), do: {:error, field: field, message: sentence}
end
