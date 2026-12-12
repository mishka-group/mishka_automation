# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.AgentAccessLive do
  @moduledoc """
  Keeps an open "Agent access" page (`automation-agent-access`, #176) up to date without a reload.

  A live component has no `handle_info/2`, but it runs in the process of the page that draws it.
  The component's `update/2` calls `follow/2` once the page is connected: the page's process
  subscribes to the person's site topics (`MishkaAutomation.Hub.Account.topics/1`) and keeps
  `{component, person}` in its own process dictionary. This plugin answers
  `RuntimeLive.OnMount.AfterCompile` by putting one `handle_info` hook on the runtime page, once,
  that hands every message to `forward/1`: a broadcast about the person's own rows
  (`MishkaAutomation.Hub.Account.mine?/2`) sends the component `live_changed: true`, and it reads
  its rows again as the person. Another person's change sends nothing, and every message goes on
  to the page.
  """

  use MishkaInstaller.Event.Hook,
    event: "RuntimeLive.OnMount.AfterCompile",
    initial: %{priority: 60}

  alias MishkaAutomation.Hub.Account
  alias Phoenix.LiveView

  @marker :automation_agent_access_live
  @key {__MODULE__, :followers}
  @kept 10

  @impl true
  def call(%LiveView.Socket{private: %{@marker => true}} = socket), do: {:reply, socket}

  def call(%LiveView.Socket{} = socket) do
    new_socket =
      socket
      |> LiveView.put_private(@marker, true)
      |> LiveView.attach_hook(@marker, :handle_info, &info/2)

    {:reply, new_socket}
  end

  def call(state), do: {:reply, state}

  @doc """
  Subscribes the calling page's process to `person`'s topics and keeps `component` (the live
  component's `@myself`) to be told of their own changes. Safe to call on every `update/2`.
  """
  @spec follow(map(), term()) :: :ok
  def follow(%{site_id: site_id} = person, component) when is_binary(site_id) do
    followers = Process.get(@key, %{})

    for topic <- Account.topics(person),
        not Map.has_key?(followers, topic),
        do: Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic)

    kept =
      Map.new(Account.topics(person), fn topic ->
        others = followers |> Map.get(topic, []) |> List.keydelete(component, 0)
        {topic, Enum.take([{component, person} | others], @kept)}
      end)

    Process.put(@key, Map.merge(followers, kept))
    :ok
  end

  def follow(_visitor, _component), do: :ok

  @doc "Tells each follower of the message's topic whose own rows it is about; `:ok` always."
  @spec forward(term()) :: :ok
  def forward(%Phoenix.Socket.Broadcast{topic: topic} = message) do
    for {component, person} <- Map.get(Process.get(@key, %{}), topic, []),
        Account.mine?(message, person),
        do: LiveView.send_update(component, live_changed: true)

    :ok
  end

  def forward(_other), do: :ok

  defp info(message, socket) do
    :ok = forward(message)
    {:cont, socket}
  end
end
