# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.ShareMastodon do
  @moduledoc """
  "Share a published post on Mastodon" (#87): as `MishkaAutomation.Template.SharePost`, and the message
  is a post of the site's Mastodon account.

  It needs no plugin: Mastodon takes a post in one request with the account's access token
  (`POST /api/v1/statuses`, the scope `write:statuses`), so its step calls the server through a
  connection of the site, whose address is the server and whose secret is the token. Mastodon
  honours the step's `idempotency-key`, so a step that is tried again posts once. A server takes 500
  letters unless it says otherwise, and counts an address as 23.

  It asks where the posts live, who reads it there, and the message's words.
  """

  @connection "Mastodon"

  defmodule Asks do
    @moduledoc "Its questions: where the posts live, the message, who reads it, and its card."
    use GuardedStruct,
      fragments: [MishkaAutomation.Template.Asks.Approver, MishkaAutomation.Template.Asks.Card]

    alias MishkaAutomation.Template.Questions

    guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check} do
      field :posts_at, String.t(),
        default: "https://example.com/blog",
        derives: "sanitize(trim) validate(string, not_empty, max_len=500)"

      field :message, String.t(),
        default: "{{input.post.title}}",
        derives: "sanitize(trim) validate(string, not_empty, max_len=2000)"

      field :connection, String.t(),
        default: "Mastodon",
        derives: "sanitize(trim) validate(string, not_empty, max_len=40)"

      field :visibility, String.t(),
        default: "public",
        derives: "sanitize(trim) validate(enum=String[public::unlisted::private])"
    end

    @doc false
    def check(attrs), do: Questions.web_address(attrs, :posts_at)
  end

  use MishkaAutomation.Template,
    key: "share_mastodon",
    label: "Share a published post on Mastodon",
    summary: "When a post goes live, it posts it on your Mastodon account after one approval.",
    settings: Asks,
    group: "Content",
    source: "Channels",
    icon: "send",
    tint: :lavender,
    usual_cost: "no model cost",
    needs: [
      %{
        kind: :extension,
        app: :mishka_blog,
        name: "Mishka Blog",
        help: "Whose posts it shares"
      },
      %{
        kind: :connection,
        name: @connection,
        help: "The address of your server and an access token that may write posts",
        connection_kind: "bearer"
      }
    ]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Template.{Questions, SharePost}

  @doc "The name of the connection it posts with, unless the person picks another."
  @spec connection() :: String.t()
  def connection, do: @connection

  @impl true
  def sample_input, do: SharePost.sample_input()

  @impl true
  def setup_keys(context) do
    [
      [
        name: :posts_at,
        type: :text,
        label: gettext("Where do your posts live?"),
        placeholder: "https://example.com/blog",
        required: true
      ],
      Questions.approver_key(context),
      [name: :message, type: :textarea, label: gettext("What the message says"), more: true],
      [
        name: :visibility,
        type: :select,
        options: [
          {gettext("Everybody"), "public"},
          {gettext("Everybody, but not in the lists of new posts"), "unlisted"},
          {gettext("Your followers"), "private"}
        ],
        label: gettext("Who reads it on Mastodon?"),
        more: true
      ],
      Questions.service_key(context, @connection)
    ] ++ Questions.card_keys()
  end

  @impl true
  def draft(answers) do
    message = SharePost.message(answers)

    SharePost.shared(answers, info(), message, [
      %{
        "type" => "http",
        "settings" => %{
          "method" => "POST",
          "connection" => answers.connection,
          "url" => "/api/v1/statuses",
          "body" => JSON.encode!(%{"status" => message, "visibility" => answers.visibility})
        }
      }
    ])
  end
end
