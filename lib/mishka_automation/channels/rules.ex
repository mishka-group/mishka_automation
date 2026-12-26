# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Rules do
  @moduledoc """
  What the people of a chat may do with a site (#60, "Who can do what here"), a rule of the account
  (`MishkaAutomation.ChannelAccount`, `rules`):

  | Rule | Asks | Begins as |
  |---|---|---|
  | `work` | who may start a workflow that waits for a chat message | `editors` |
  | `answer` | who may answer a decision card that was put in a room | `linked` |

  | Who | |
  |---|---|
  | `everyone` | everybody in the chat, a guest too. Never for `answer` |
  | `linked` | a person who linked their account of this site |
  | `editors` | a linked person who may change the workflow |
  | `admin` | nobody from the chat: only in the admin |

  A room may be stricter than its account, never looser (`work/2`). A rule says who may ask. What they
  may do is still their own rights on the site: a card is answered as in the admin, or refused.
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext

  @order ~w(everyone linked editors admin)

  guardedstruct authorized_fields: true do
    field :work, String.t(),
      default: "editors",
      derives: "validate(enum=String[everyone::linked::editors::admin])"

    field :answer, String.t(),
      default: "linked",
      derives: "validate(enum=String[linked::admin])"
  end

  @doc "The rules of `account`, each as it begins until a person changed it."
  @spec of(%{:rules => map(), optional(atom()) => term()}) :: t()
  def of(%{rules: rules}) do
    {:ok, rules} = builder(rules)
    rules
  end

  @doc "The rules as an account keeps them."
  @spec kept(t()) :: %{String.t() => String.t()}
  def kept(%{work: work, answer: answer}), do: %{"work" => work, "answer" => answer}

  @doc "Every answer to who may start a workflow, from everybody to nobody."
  @spec people() :: [String.t()]
  def people, do: @order

  @doc "Every answer to who may answer a card."
  @spec answerers() :: [String.t()]
  def answerers, do: ["linked", "admin"]

  @doc "Who may start a workflow from `room` of `account`: the stricter of the two."
  @spec work(
          %{:rules => map(), optional(atom()) => term()},
          %{:work => String.t() | nil, optional(atom()) => term()}
        ) :: String.t()
  def work(account, %{work: here}), do: stricter(of(account).work, here)

  defp stricter(rule, nil), do: rule
  defp stricter(rule, here), do: Enum.max_by([rule, here], &place/1)

  defp place(rule), do: Enum.find_index(@order, &(&1 == rule))

  @doc "What a page calls `who`."
  @spec label(String.t()) :: String.t()
  def label("everyone"), do: gettext("Everyone in the chat")
  def label("linked"), do: gettext("Linked people")
  def label("editors"), do: gettext("Linked editors")
  def label("admin"), do: gettext("Only in the admin")
end
