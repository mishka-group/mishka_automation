# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.PostEvents do
  @moduledoc """
  Automation's plugin on its own `"automation:trigger_events"`: the words and the fields of the
  blog's `"blog:post:published"`, which fires once a post goes live, however it did: its Publish
  button, a master's, a post saved as published or its scheduled time. `after_publish` hears the
  buttons only, so a person and an agent who say "when a post is published" are offered this one.

  A run reads the post under `input.post` (`{{input.post.title}}`), its fields those of the resource
  the blog's own post events name. Nothing is said while no code fires the event.
  """

  use MishkaInstaller.Event.Hook, event: "automation:trigger_events", initial: %{priority: 50}

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Triggers.Events
  alias MishkaInstaller.Event.Discovery

  @published "blog:post:published"
  @post "blog:blog_post:after_save"

  @impl true
  def call(%{events: events} = data) do
    case Discovery.fetch(@published) do
      {:ok, _fired} -> {:reply, %{data | events: events ++ [published()]}}
      :error -> {:reply, data}
    end
  end

  defp published,
    do: %{
      key: @published,
      label: gettext_noop("A blog post is published (any way)"),
      fields: post_fields() ++ ["site_id", "actor"],
      id: [:post]
    }

  defp post_fields do
    with {:ok, %{modules: modules}} <- Discovery.fetch(@post),
         resource when not is_nil(resource) <- Enum.find(modules, &Ash.Resource.Info.resource?/1) do
      Enum.map(Events.names(resource), &"post.#{&1}")
    else
      _not_known -> ["post"]
    end
  end
end
