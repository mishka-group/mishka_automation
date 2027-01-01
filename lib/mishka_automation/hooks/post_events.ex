# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.PostEvents do
  @moduledoc """
  Automation's plugin on its own `"automation:trigger_events"`: the words and the fields of the
  blog's two events for every way a post goes live: its Publish button, a master's, a post saved as
  published or its scheduled time.

    * `"blog:post:published"`, once it is live. `after_publish` hears the buttons only, so a person
      and an agent who say "when a post is published" are offered this one. A run reads the post
      under `input.post` (`{{input.post.title}}`).
    * `"blog:post:before_publish"`, before it is. A workflow lets it pass or refuses it with a
      sentence (`MishkaAutomation.Triggers.Answer`), and reads the post as it would be saved, its
      fields right under `input` (`{{input.title}}`).

  The first stands first among the events of a post, and the Audit's button starts on it in place of
  the second (`MishkaAutomation.Triggers.Events.told_after/1`). The blog's own two for its Publish
  button (`after_publish`, `before_publish`) say that they hear the button alone.

  The fields are those of the resource the blog's own post events name. None is told while no
  code fires it.
  """

  use MishkaInstaller.Event.Hook, event: "automation:trigger_events", initial: %{priority: 50}

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Triggers.Events
  alias MishkaInstaller.Event.Discovery

  @published "blog:post:published"
  @before "blog:post:before_publish"
  @button "blog:blog_post:after_publish"
  @before_button "blog:blog_post:before_publish"
  @post "blog:blog_post:after_save"
  @resource "blog:blog_post"

  @impl true
  def call(%{events: events} = data) do
    told =
      for key <- [@published, @before, @button, @before_button],
          match?({:ok, _}, Discovery.fetch(key)),
          do: told(key)

    {:reply, %{data | events: events ++ told}}
  end

  defp told(@published),
    do: %{
      key: @published,
      label: gettext_noop("A blog post is published (any way)"),
      among: @resource,
      fields: published_fields(post_fields()) ++ ["site_id", "actor"],
      id: [:post],
      words: :ours
    }

  defp told(@before),
    do: %{
      key: @before,
      label: gettext_noop("Before a blog post is published (any way)"),
      among: @resource,
      fields: post_fields(),
      answer: :changeset,
      after: @published,
      once: gettext_noop("Start once a blog post is published instead"),
      words: :ours
    }

  defp told(@button),
    do: %{
      key: @button,
      label: gettext_noop("Blog post: its Publish button is pressed (the button alone)"),
      fields: post_fields()
    }

  defp told(@before_button),
    do: %{
      key: @before_button,
      label: gettext_noop("Blog post: before its Publish button (the button alone)"),
      fields: post_fields(),
      after: @button,
      once: gettext_noop("Start once its Publish button is pressed instead")
    }

  defp published_fields([]), do: ["post"]
  defp published_fields(names), do: Enum.map(names, &"post.#{&1}")

  defp post_fields do
    with {:ok, %{modules: modules}} <- Discovery.fetch(@post),
         resource when not is_nil(resource) <- Enum.find(modules, &Ash.Resource.Info.resource?/1) do
      Events.names(resource)
    else
      _not_known -> []
    end
  end
end
