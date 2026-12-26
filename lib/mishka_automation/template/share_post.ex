# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.SharePost do
  @moduledoc """
  "Share a published post" (#34): when a post of the blog goes live, however it did
  (`blog:post:published`: published by a person, at its scheduled time or by a tool), a person sees
  the message, and once they approve it goes to one channel of the site
  (`MishkaAutomation.StepType.SendMessage`, `MishkaAutomation.Channel`). No model is asked.

  It asks which channel, where the posts live (the event hands the post, not its address) and the
  message's words, where `{{input.post.title}}`, `{{input.post.excerpt}}` and any other field of
  the post may be written in. Several channels are several workflows of it. It needs the blog.
  """

  defmodule Asks do
    @moduledoc "Its questions: the channel, where the posts live, the message and its card."
    use GuardedStruct,
      fragments: [MishkaAutomation.Template.Asks.Approver, MishkaAutomation.Template.Asks.Card]

    alias MishkaAutomation.Template.Questions

    guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check} do
      # An example, so the form asks for a channel; the Audit of a draft made without one names it.
      field :channel, String.t(),
        default: "example-channel",
        derives: "sanitize(trim) validate(string, not_empty, max_len=80)"

      field :posts_at, String.t(),
        default: "https://example.com/blog",
        derives: "sanitize(trim) validate(string, not_empty, max_len=500)"

      field :message, String.t(),
        default: "{{input.post.title}}",
        derives: "sanitize(trim) validate(string, not_empty, max_len=2000)"
    end

    @doc false
    def check(attrs), do: Questions.web_address(attrs, :posts_at)
  end

  @event "blog:post:published"

  use MishkaAutomation.Template,
    key: "share_post",
    label: "Share a published post",
    summary: "When a post goes live, it sends it to a channel of yours after one approval.",
    settings: Asks,
    group: "Content",
    source: "Channels",
    icon: "send",
    tint: :green,
    usual_cost: "no model cost",
    needs: [
      %{
        kind: :extension,
        app: :mishka_blog,
        name: "Mishka Blog",
        help: "Whose posts it shares"
      }
    ]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.StepType.SendMessage
  alias MishkaAutomation.Template.Questions

  @doc "The CMS event it starts on."
  @spec event() :: String.t()
  def event, do: @event

  @impl true
  def sample_input,
    do: %{"post" => %{"title" => "Blue mugs are back", "slug" => "blue-mugs-are-back"}}

  @impl true
  def setup_keys(context) do
    [channel | _message] = SendMessage.setup_keys(context)

    [
      Keyword.merge(channel,
        label: gettext("Which channel does it go to?"),
        placeholder: gettext("A channel of this site"),
        required: true
      ),
      [
        name: :posts_at,
        type: :text,
        label: gettext("Where do your posts live?"),
        placeholder: "https://example.com/blog",
        required: true
      ],
      Questions.approver_key(context),
      [name: :message, type: :textarea, label: gettext("What the message says"), more: true]
    ] ++ Questions.card_keys()
  end

  @impl true
  def draft(answers) do
    message = message(answers)

    shared(answers, info(), message, %{
      "type" => "cms.send_message",
      "settings" => %{
        "channel" => answers.channel,
        "subject" => "{{input.post.title}}",
        "text" => message
      }
    })
  end

  @doc """
  The workflow that asks a person about `message` when a post goes live, and then runs the step
  `send` (its type and its settings): `info` names it.
  """
  @spec shared(map(), map(), String.t(), map()) :: map()
  def shared(answers, info, message, send) do
    %{
      "meta" => %{"name" => info.label, "description" => info.summary},
      "triggers" => [%{"type" => "event", "settings" => %{"event" => @event}}],
      "groups" => [
        %{"key" => "ask", "name" => gettext("Ask a person"), "x" => 0, "y" => 0},
        %{"key" => "share", "name" => gettext("Share it"), "x" => 360, "y" => 0}
      ],
      "steps" => [
        %{
          "id" => "approve",
          "group" => "ask",
          "type" => "approval",
          "name" => gettext("Approve the message"),
          "settings" =>
            answers
            |> Questions.card(gettext("Send this message?"))
            |> Map.merge(%{"title" => "{{input.post.title}}", "body" => message})
        },
        Map.merge(send, %{
          "id" => "send",
          "group" => "share",
          "name" => gettext("Send the message")
        })
      ],
      "pipes" => [
        %{
          "from" => "ask",
          "to" => "share",
          "on" => "approved",
          "label" => gettext("Approved")
        }
      ]
    }
  end

  @doc "What the message says: its words, and under them the post's address."
  @spec message(%{
          :message => String.t(),
          :posts_at => String.t(),
          optional(atom()) => term()
        }) :: String.t()
  def message(%{message: message, posts_at: posts_at}),
    do: message <> "\n\n" <> String.trim_trailing(posts_at, "/") <> "/{{input.post.slug}}"
end
