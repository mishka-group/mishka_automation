# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.AskedCard do
  @moduledoc """
  What an agent does with its own question while it waits for a person (#13): the card a call of
  the MCP hub that asks first opened (`MishkaAutomation.Hub.Call`), by the call's id. The hub's
  fixed tools `decision_add_line` and `decision_take_back` (`MishkaAutomation.HubDoor`) are these
  two, so every group's agent has them, beside `decision_status`.

    * `add_line/3` puts a line under the request, with the agent's name and the time: at most
      five of 500 letters each. A yes still runs the call as it was asked, and the card ends when
      it would have;
    * `take_back/3` ends the card: it leaves the deck of everyone who looks at it, stays in the
      history with the agent's name and its reason, and the call never runs. A yes or a no that
      was given first stands.

  `server_removed/1` ends every open card of an outside server's tools once the server is removed
  (`MishkaAutomation.HubServer :remove`): the call can't happen any more, so the card says so with
  the server's name, nobody answers it, and the agent reads why (`server_removed`). The card of a
  run's step that asks about such tools ends the same way, and its run goes on without them.

  `person_gone/2` ends every open card of a person who may use the hub no more: they left the site,
  lost what let them in, or their account was removed. Their keys stop at the same moment, so the call
  can't happen any more, and nobody answers for them. The agent of a person who is let in again reads
  why (`person_gone`) and asks anew.

  `client_gone/2` ends every open card of a key or an agent's sign-in that is revoked
  (`MishkaAutomation.HubClient :revoke`). Only the client that asked can fetch the answer
  (`MishkaAutomation.Hub.Call.own/2`), another key of the same person cannot, so a yes would run
  nothing. A client whose time ran out may still be given a new key, so its cards end only once a
  person opens one or says yes to it (`key_over?/1`); the client of a machine that is unpaired and
  may be paired again only pauses, and its cards wait.

  `tools_changed/1` draws the open cards of an outside server's tools again once the server says other
  words for them, the card of a workflow's step or of its agent that calls one too.

  `look_again/1` is asked when a person opens the card of a change (`changes_record?/1`) and by
  their yes (`MishkaAutomation.Resources.Changes.AsShown`): when the record changed since the card was
  drawn, the card is drawn again with the values of now, and says so while it is open
  (`MishkaAutomation.Decisions.Card.since/1`). An ended card is never looked at again: it is what was
  asked and what was answered.

  Only the agent that asked adds a line or takes its question back: the same key or sign-in of the
  same person (`MishkaAutomation.Hub.Call.own/2`), on the site the call acts on; another's call is not
  found, as `decision_status` says it. A card a workflow's own step opened has no call here, so
  neither reaches it. Each one that is done, and each refusal of a card that waits no more, leaves a line in
  the hub's log (`MishkaAutomation.HubCall`), with the call's id and never the words.

  Queries: the call, its card, the card locked and written, the site's open cards counted for the
  menu as after any change of a card, the log's line; taking back writes the call's end too.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.CodingMachine
  alias MishkaAutomation.Hub.{Asked, Auth, Call, Caller, Servers}
  alias MishkaAutomation.{HubCall, HubClient}
  alias MishkaAutomation.Resources.Changes.AgentOnCard
  alias MishkaAutomation.ToolChange
  alias MishkaAutomation.Tools
  alias MishkaAutomation.Tools.Handed
  alias MishkaAutomation.Wait
  alias MishkaCmsCore.Accounts.User

  @line_tool "decision_add_line"
  @back_tool "decision_take_back"

  @type answer :: {:ok, map()} | {:refused, :call_not_found | {:not_waiting, String.t()}}

  @doc "Adds `line` under the request of the asked call `call_id` of `caller`: how many it has now."
  @spec add_line(Caller.t(), String.t(), String.t()) :: answer()
  def add_line(%Caller{} = caller, call_id, line) do
    with {:ok, call, card} <- own(caller, call_id),
         {:ok, card} <- write(caller, call, card, {@line_tool, :agent_add_line, %{line: line}}) do
      lines = length(card.decision["lines"])
      {:ok, %{lines: lines, left: AgentOnCard.most() - lines}}
    end
  end

  @doc "Takes the question of the asked call `call_id` of `caller` back, with the reason `why`."
  @spec take_back(Caller.t(), String.t(), String.t()) :: answer()
  def take_back(%Caller{} = caller, call_id, why) do
    with {:ok, call, card} <- own(caller, call_id),
         {:ok, _card} <- write(caller, call, card, {@back_tool, :agent_take_back, %{why: why}}) do
      Call.ended(call, :taken_back)
      {:ok, %{}}
    end
  end

  @doc """
  Ends the open cards that ask about `server`'s tools only: those of the hub's calls, with the
  calls, and those of the runs' steps ("Use a CMS tool", an agent's Tool review), whose runs go on
  without the tools. A card that asks about another tool too stays: a yes runs that one. One read
  of the calls and one of the cards, which locks them, so an answer given before stands and one
  given after finds the card ended; then two writes a call's card, and a run's card wakes its run.
  """
  @spec server_removed(struct()) :: :ok
  def server_removed(server) do
    named = Servers.tools_start(server.prefix)

    calls =
      HubCall
      |> Ash.Query.filter(
        outcome == :asked and is_nil(ran_at) and not is_nil(card_id) and contains(tool, ^named)
      )
      |> Ash.read!(authorize?: false, tenant: server.site_id)
      |> Map.new(&{&1.card_id, &1})

    Wait
    |> Ash.Query.filter(
      kind == :decision and state == :open and
        (id in ^Map.keys(calls) or fragment("(? ->> 'outside') = ?", decision, ^server.prefix))
    )
    |> Ash.Query.lock(:for_update)
    |> Ash.read!(authorize?: false, tenant: server.site_id)
    |> Enum.each(&end_card(&1, calls[&1.id], server))
  end

  @doc """
  Ends the open cards that act as the person `user_id`, on every site, when the hub's door would
  refuse that person for the call now (`MishkaAutomation.Hub.Auth.may_act?/3`), with their calls and
  one line a site in the activity log, whose actor is `by`, who changed the account. One read for a
  person no card acts as. An answer given before stands.
  """
  @spec person_gone(String.t(), map() | nil) :: :ok
  def person_gone(user_id, by \\ nil) when is_binary(user_id) do
    Wait
    |> Ash.Query.for_read(:engine_read)
    |> Ash.Query.filter(
      purpose == :hub and state == :open and
        fragment("(? ->> 'acts_as') = ?", decision, ^user_id)
    )
    |> Ash.Query.select([:id, :site_id])
    |> Ash.read!(authorize?: false)
    |> case do
      [] -> :ok
      cards -> cards |> cannot_act(user_id) |> Enum.each(&end_all(&1, by))
    end
  end

  # The cards whose call its person may make no more, with the call, by site.
  defp cannot_act(cards, user_id) do
    person =
      Ash.get!(User, user_id,
        load: [permissions: [:name]],
        authorize?: false,
        not_found_error?: false
      )

    calls =
      HubCall
      |> Ash.Query.for_read(:engine_read)
      |> Ash.Query.filter(
        card_id in ^Enum.map(cards, & &1.id) and outcome == :asked and is_nil(ran_at)
      )
      |> Ash.read!(authorize?: false)

    calls
    |> Enum.reject(fn call ->
      Auth.may_act?(person, call.site_id, call.group) and
        Auth.may_act?(person, call.pending["asked_on"] || call.site_id, call.group)
    end)
    |> Enum.group_by(& &1.site_id, &{&1.card_id, &1})
  end

  defp end_all({site_id, calls}, by) do
    calls = Map.new(calls)

    {:ok, _ended} =
      Ash.transact([Wait, HubCall, ToolChange], fn ->
        calls
        |> Map.keys()
        |> open_locked(site_id)
        |> Enum.map(fn card ->
          card
          |> Ash.Changeset.for_update(:person_gone, %{}, tenant: site_id, authorize?: false)
          |> Ash.update!()

          Call.ended(calls[card.id], :person_gone)
        end)
        |> told(site_id, by)
      end)

    :ok
  end

  defp told([], _site_id, _by), do: :none

  defp told(ended, site_id, by) do
    ToolChange
    |> Ash.Changeset.for_create(:cards_ended, %{to: to_string(length(ended))},
      tenant: site_id,
      actor: by,
      authorize?: false
    )
    |> Ash.create!()
  end

  @doc """
  Ends the open cards that `client` asked, on every site, with their calls: `:revoked` for good, or
  `:ended` once its time ran out. One read for a client that asked nothing. An answer given before
  stands.
  """
  @spec client_gone(struct(), :revoked | :ended) :: :ok
  def client_gone(%HubClient{} = client, how) when how in [:revoked, :ended] do
    HubCall
    |> Ash.Query.for_read(:engine_read)
    |> Ash.Query.filter(
      client_id == ^client.id and outcome == :asked and is_nil(ran_at) and not is_nil(card_id)
    )
    |> Ash.read!(authorize?: false)
    |> Enum.group_by(& &1.site_id, &{&1.card_id, &1})
    |> Enum.each(&end_asked(&1, said_gone(client, how)))
  end

  defp said_gone(%{kind: :agent}, _how), do: "sign_in"
  defp said_gone(_key, how), do: Atom.to_string(how)

  defp end_asked({site_id, calls}, how) do
    calls = Map.new(calls)

    {:ok, _ended} =
      Ash.transact([Wait, HubCall], fn ->
        for card <- open_locked(Map.keys(calls), site_id) do
          card
          |> Ash.Changeset.for_update(:client_gone, %{how: how},
            tenant: site_id,
            authorize?: false
          )
          |> Ash.update!()

          Call.ended(calls[card.id], :client_gone)
        end
      end)

    :ok
  end

  defp open_locked(ids, site_id) do
    Wait
    |> Ash.Query.filter(id in ^ids and state == :open)
    |> Ash.Query.lock(:for_update)
    |> Ash.read!(authorize?: false, tenant: site_id)
  end

  @doc """
  Whether the key or sign-in that asked the open hub `card` ran out of time, and with it every open
  card it asked, which end now. False for a client that is live or only paused.
  """
  @spec key_over?(struct()) :: boolean()
  def key_over?(%{purpose: :hub, state: :open} = card) do
    with {:ok, %HubCall{client_id: <<_::binary>> = id}} <- waiting_call(card),
         {:ok, %HubClient{} = client} <- run_out(id),
         false <- paused?(client) do
      :ok = client_gone(client, :ended)
      true
    else
      _live_or_paused -> false
    end
  end

  def key_over?(_card), do: false

  defp run_out(client_id) do
    HubClient
    |> Ash.Query.for_read(:engine_read)
    |> Ash.Query.filter(id == ^client_id and is_nil(revoked_at) and ends_at <= now())
    |> Ash.read_one(authorize?: false)
  end

  # Unpaired, its machine keeps when the client would have ended, to give it back.
  defp paused?(client) do
    CodingMachine
    |> Ash.Query.filter(hub_client_id == ^client.id and not is_nil(client_ended_from))
    |> Ash.exists?(authorize?: false, tenant: client.site_id)
  end

  @doc """
  Draws the open cards again, of the hub's calls and of the runs' steps, that ask about a tool of
  `server` which is not as they show it, once the server lists other tools, so a person reads its
  words of now before they answer.
  """
  @spec tools_changed(struct()) :: :ok
  def tools_changed(server) do
    named = Servers.tools_start(server.prefix)

    calls =
      HubCall
      |> Ash.Query.filter(
        outcome == :asked and is_nil(ran_at) and string_starts_with(tool, ^named)
      )
      |> Ash.Query.select([:card_id])
      |> Ash.read!(authorize?: false, tenant: server.site_id)

    steps =
      Wait
      |> Ash.Query.filter(
        kind == :decision and state == :open and
          contains(fragment("(? ->> 'calls')", decision), ^("\"" <> named))
      )
      |> Ash.Query.select([:id])
      |> Ash.read!(authorize?: false, tenant: server.site_id)

    for id when is_binary(id) <- Enum.map(calls, & &1.card_id) ++ Enum.map(steps, & &1.id),
        {:ok, %Wait{state: :open} = card} <- [
          Ash.get(Wait, id, authorize?: false, tenant: server.site_id)
        ],
        do: look_again(card)

    :ok
  end

  @doc "How many times `card` was drawn: once when it opened, once more each time its record had changed."
  @spec drawn(struct()) :: pos_integer()
  def drawn(%{decision: %{"drawn" => drawn}}) when is_integer(drawn), do: drawn
  def drawn(_card), do: 1

  @doc "Whether the hub `card` asks to change or remove a record of the CMS. No query."
  @spec changes_record?(struct()) :: boolean()
  def changes_record?(%{decision: %{"tool" => name}, site_id: site_id}) do
    case Tools.of(name, site_id) do
      %{resource: resource, action: action} when not is_nil(resource) ->
        Ash.Resource.Info.action(resource, action).type in [:update, :destroy]

      _no_action ->
        false
    end
  end

  def changes_record?(_card), do: false

  @doc """
  Whether the record of the hub `card` is as the card shows it, for a yes: `:as_shown`, or
  `{:changed, sentence}`, what the person reads once the card was drawn again, here or by another's
  yes. A call that names no record is as it was asked, unless its action would refuse it by now: then
  the sentence says why, and nothing is approved.
  """
  @spec look_again(struct()) :: :as_shown | {:changed, String.t()}
  def look_again(%{id: id, site_id: site_id} = card) do
    with {:ok, %Wait{state: :open} = now} <-
           Ash.get(Wait, id, authorize?: false, tenant: site_id),
         {:over, false} <- {:over, key_over?(now)},
         {:drawn, true} <- {:drawn, drawn(now) == drawn(card)},
         {:changed, drawing} <- looked(now) do
      now
      |> Ash.Changeset.for_update(:draw_again, drawing, authorize?: false, tenant: site_id)
      |> Ash.update()

      {:changed, read_again(card)}
    else
      {:over, true} -> {:changed, over()}
      {:drawn, false} -> {:changed, read_again(card)}
      {:refused, why} -> {:changed, not_any_more(why)}
      _as_shown_or_ended -> :as_shown
    end
  end

  # A step's card keeps what it hands its tools, which nothing of the server's changes. A tool that is
  # not listed, or is off, is what the run waits for, or its agent is told, once it goes on.
  defp looked(%{decision: %{"calls" => [%{"does" => <<_::binary>>} | _more] = calls}} = card) do
    decision = card.decision
    tools = Enum.map(calls, &Tools.of(&1["name"], card.site_id))

    with true <- Enum.all?(tools, &match?(%{claim: %{place: _place}}, &1)),
         mark when mark != nil <- decision["handed"],
         now when now != mark <- marks_now(decision, tools) do
      said = Enum.map(tools, &Asked.does/1)

      {:changed,
       %{
         shown: %{
           "since" => Handed.tool_changed(),
           "body" =>
             reworded(decision["body"], calls |> Enum.map(& &1["does"]) |> Enum.zip(said)),
           "calls" => Enum.zip_with(calls, said, &Map.put(&1, "does", &2)),
           "handed" => now
         },
         seen: %{}
       }}
    else
      _as_shown_or_not_there -> :as_shown
    end
  end

  defp looked(card) do
    with {:ok, %HubCall{} = call} <- waiting_call(card),
         {:ok, caller} <- asker(call, card),
         {:changed, told, shown, seen} <- Call.look_again(caller, call),
         do: {:changed, %{shown: Map.put(shown, "since", told), call: call, seen: seen}}
  end

  defp marks_now(%{"card_class" => "tool_review"}, tools),
    do: tools |> Enum.map(&{&1.name, Asked.mark(&1)}) |> Asked.seal()

  defp marks_now(%{"handed" => mark}, [tool]), do: Handed.reseal(mark, Asked.marks(tool))

  # The words of a tool stand on a line of their own, so no value that repeats them is changed.
  defp reworded(body, words) do
    now = Map.new(words)

    body
    |> String.replace_prefix(Handed.tool_changed() <> "\n\n", "")
    |> String.split("\n")
    |> Enum.map_join("\n", &Map.get(now, &1, &1))
  end

  defp read_again(%{decision: %{"calls" => [_outside | _more]}}), do: tool_read_again()
  defp read_again(%{decision: %{"tool" => "outside:" <> _tool}}), do: tool_read_again()

  defp read_again(_card),
    do:
      gettext(
        "The record changed after this was asked, so nothing was approved. The card shows it as it is now: read it again, then answer."
      )

  defp over,
    do:
      gettext(
        "The key this agent used has ended, so nothing was approved. The agent asks again with a new one."
      )

  defp tool_read_again,
    do:
      gettext(
        "The tool changed after this was asked, so nothing was approved. The card says what it does now: read it again, then answer."
      )

  defp not_any_more(why),
    do:
      gettext(
        "Nothing was approved, because this cannot be done any more: {$why} Say no to close it.",
        why: why
      )

  defp waiting_call(card) do
    HubCall
    |> Ash.Query.filter(card_id == ^card.id and outcome == :asked and is_nil(ran_at))
    |> Ash.read_first(authorize?: false, tenant: card.site_id)
  end

  # Who asked, as the door knew them: the person the call acts as, read fresh, on the site whose
  # address they asked on.
  defp asker(call, card) do
    with {:ok, %{} = user} <-
           Ash.get(User, call.user_id, load: [permissions: [:name]], authorize?: false) do
      Caller.builder(%{
        user: user,
        site_id: call.pending["asked_on"],
        client_id: call.client_id,
        client_name: card.decision["agent"],
        client_app: card.decision["app"],
        group: call.group,
        read_only: false
      })
    end
  end

  defp end_card(card, call, server) do
    card
    |> Ash.Changeset.for_update(:server_removed, %{server: server.name},
      tenant: server.site_id,
      authorize?: false
    )
    |> Ash.update!()

    if call, do: Call.ended(call, :server_removed)
  end

  defp own(caller, call_id) do
    with {:ok, %HubCall{} = call} <- Call.own(caller, call_id),
         {:ok, %Wait{} = card} <-
           Ash.get(Wait, call.card_id, authorize?: false, tenant: call.site_id) do
      {:ok, call, card}
    else
      _none -> {:refused, :call_not_found}
    end
  end

  defp write(caller, call, card, {tool, action, words}) do
    started = System.monotonic_time()
    facts = %{started: started, args: %{"call" => call.id}}
    there = %{caller | site_id: call.site_id}

    card
    |> Ash.Changeset.for_update(action, Map.put(words, :agent, agent(caller)),
      tenant: call.site_id,
      authorize?: false
    )
    |> Ash.update()
    |> case do
      {:ok, written} ->
        Call.log(there, tool, :ok, facts)
        {:ok, written}

      {:error, error} ->
        Call.log(there, tool, :refused, Map.put(facts, :reason, "not_waiting"))
        {:refused, {:not_waiting, sentence(error)}}
    end
  end

  defp agent(%Caller{client_name: name}) when is_binary(name), do: String.slice(name, 0, 160)
  defp agent(_caller), do: nil

  defp sentence(%{errors: [%{message: message} | _]}) when is_binary(message), do: message
  defp sentence(error), do: Exception.message(error)
end
