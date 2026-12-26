# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Rules do
  @moduledoc """
  What the people of a chat may do with a site, and what the site says there by itself (#60, "Who can
  do what here"), a rule of the account (`MishkaAutomation.ChannelAccount`, `rules`):

  | Rule | Asks | Begins as |
  |---|---|---|
  | `work` | who may start a workflow that waits for a chat message | `editors` |
  | `answer` | who may answer a decision card that was put in a room | `linked` |
  | `reply` | whether an answer to the message that asked goes out by itself (`MishkaAutomation.Channels.Reply`) | `alone` |

  | Who | |
  |---|---|
  | `everyone` | everybody in the chat, a guest too. Never for `answer` |
  | `linked` | a person who linked their account of this site |
  | `editors` | a linked person who may change the workflow |
  | `admin` | nobody from the chat: only in the admin |

  | How it replies | |
  |---|---|
  | `alone` | nobody is asked, inside the limits below |
  | `ask` | each answer waits for a person |
  | `never` | nothing is said there |

  The limits of what goes out by itself: `a_writer` and `a_room`, how much one person and one room may
  start in a day; `a_run`, how many answers of one run ask nobody; `letters`, the longest of them;
  `links`, whether one may lead out of the site (`site` or `any`).

  A room may be stricter than its account, never looser (`work/2`, `reply/2`). A rule says who may ask.
  What they may do is still their own rights on the site: a card is answered as in the admin, or refused.
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext

  @order ~w(everyone linked editors admin)
  @replies ~w(alone ask never)
  @rules [:work, :answer, :reply, :a_writer, :a_room, :a_run, :letters, :links]

  guardedstruct authorized_fields: true do
    field :work, String.t(),
      default: "editors",
      derives: "validate(enum=String[everyone::linked::editors::admin])"

    field :answer, String.t(),
      default: "linked",
      derives: "validate(enum=String[linked::admin])"

    field :reply, String.t(),
      default: "alone",
      derives: "validate(enum=String[alone::ask::never])"

    field :a_writer, integer(),
      default: 20,
      derives: "validate(integer, min_len=1, max_len=1000)"

    field :a_room, integer(),
      default: 200,
      derives: "validate(integer, min_len=1, max_len=10000)"

    field :a_run, integer(),
      default: 3,
      derives: "validate(integer, min_len=1, max_len=20)"

    field :letters, integer(),
      default: 4_000,
      derives: "validate(integer, min_len=100, max_len=4000)"

    field :links, String.t(),
      default: "site",
      derives: "validate(enum=String[site::any])"
  end

  @typedoc "What has the rules: an account, or what a caller read of one."
  @type ruled :: %{:rules => map(), optional(atom()) => term()}

  @doc "The names of the rules, as an action takes them."
  @spec names() :: [atom()]
  def names, do: @rules

  @doc "The rules of `account`, each as it begins until a person changed it."
  @spec of(ruled()) :: t()
  def of(%{rules: rules}) do
    {:ok, rules} = builder(rules)
    rules
  end

  @doc "The rules as an account keeps them."
  @spec kept(t()) :: %{String.t() => String.t() | integer()}
  def kept(rules), do: Map.new(@rules, &{to_string(&1), Map.fetch!(rules, &1)})

  @doc "Every answer to who may start a workflow, from everybody to nobody."
  @spec people() :: [String.t()]
  def people, do: @order

  @doc "Every answer to who may answer a card."
  @spec answerers() :: [String.t()]
  def answerers, do: ["linked", "admin"]

  @doc "Every way an answer goes out, from the loosest to the strictest."
  @spec replies() :: [String.t()]
  def replies, do: @replies

  @doc "Every answer to where a link of such an answer may lead."
  @spec links() :: [String.t()]
  def links, do: ["site", "any"]

  @doc "Who may start a workflow from `room` of `account`: the stricter of the two."
  @spec work(ruled(), %{:work => String.t() | nil, optional(atom()) => term()}) :: String.t()
  def work(account, %{work: here}), do: stricter(@order, of(account).work, here)

  @doc """
  How an answer goes out in `room` of `account`: the stricter of the two. A channel, which many read and
  few write in, asks first until its room says otherwise.
  """
  @spec reply(
          ruled(),
          %{:reply => String.t() | nil, :kind => atom(), optional(atom()) => term()}
        ) :: String.t()
  def reply(account, room),
    do: stricter(@replies, of(account).reply, room.reply || begins(room.kind))

  defp begins(:channel), do: "ask"
  defp begins(_direct_or_group), do: nil

  defp stricter(_order, rule, nil), do: rule

  defp stricter(order, rule, here),
    do: Enum.max_by([rule, here], fn one -> Enum.find_index(order, &(&1 == one)) end)

  @doc "What a page calls `who`, a way to reply or where a link leads."
  @spec label(String.t()) :: String.t()
  def label("everyone"), do: gettext("Everyone in the chat")
  def label("linked"), do: gettext("Linked people")
  def label("editors"), do: gettext("Linked editors")
  def label("admin"), do: gettext("Only in the admin")
  def label("alone"), do: gettext("Runs alone")
  def label("ask"), do: gettext("Asks first")
  def label("never"), do: gettext("Never")
  def label("site"), do: gettext("This site's only")
  def label("any"), do: gettext("Any")
end
