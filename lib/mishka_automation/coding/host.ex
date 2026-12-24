# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Host do
  @moduledoc """
  A code host (#24): where a repository, its issues and its pull requests are. A module behind
  mishka_installer's event `"automation:coding:hosts"` (the `:coding_hosts` kind of
  `MishkaAutomation.Plugins`). It speaks the host's own words and nothing else: it keeps no row,
  starts no process and retries nothing.

  Every callback is handed the site's `connection` to the host
  (`MishkaAutomation.Connection` of the kind `connection_kind` names) first. That
  connection reads code and opens pull requests, and cannot push: the push is the machine's, with a
  credential the site never has. So a host is asked for the `tree` of a pushed commit, and only a
  commit whose tree is the one the checks ran on gets a pull request.

  A failure is one sentence a person can act on, with nothing of the credential in it.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  @typedoc "A repository, its key the one a task keeps (`\"owner/name\"`)."
  @type repository :: %{key: String.t(), name: String.t(), url: String.t(), branch: String.t()}

  @typedoc "The work an issue, a pull request or a link describes. All of its text is untrusted."
  @type work :: %{
          title: String.t(),
          body: String.t(),
          url: String.t(),
          comments: [%{by: String.t(), text: String.t()}],
          outside?: boolean()
        }

  @typedoc """
  What a pull request is opened with. `tree` is the tree the checks ran on, and `issue` the number
  of the task's own issue, the only one the pull request may close. The host writes that line
  itself: the title and the body are text that closes nothing and tells nobody.
  """
  @type proposal :: %{
          required(:branch) => String.t(),
          required(:base) => String.t(),
          required(:tree) => String.t(),
          required(:title) => String.t(),
          required(:body) => String.t(),
          required(:draft?) => boolean(),
          optional(:issue) => String.t() | nil
        }

  guardedstruct do
    field :connection_kind, String.t(),
      enforce: true,
      derives: "validate(string, not_empty)",
      doc: "The key of the connection kind that signs in to it."

    callback :repositories,
             [connection :: struct(), search :: String.t(), page :: pos_integer()],
             {:ok, %{repositories: [repository()], more?: boolean()}} | {:error, String.t()},
             doc: "One page of the repositories the connection reaches, those `search` names."

    callback :address,
             [connection :: struct(), repository :: String.t()],
             {:ok, String.t()} | {:error, String.t()},
             doc:
               "The https address a machine clones the repository from, with no credential in it. It asks nobody."

    callback :work,
             [connection :: struct(), repository :: String.t(), reference :: String.t()],
             {:ok, work()} | {:error, String.t()},
             doc: "What `reference`, a number in the repository or a link to the host, asks for."

    callback :commit,
             [connection :: struct(), repository :: String.t(), ref :: String.t() | nil],
             {:ok, %{sha: String.t(), tree: String.t()}} | {:error, String.t()},
             doc:
               "The commit a branch or a hash names, and the hash of its tree; the last one of the first branch for nil."

    callback :propose,
             [connection :: struct(), repository :: String.t(), proposal :: proposal()],
             {:ok, %{number: pos_integer(), url: String.t()}} | {:error, String.t()},
             doc:
               "Opens a pull request when the branch holds `tree`, or answers the open one the same branch already has."

    callback :statuses,
             [connection :: struct(), repository :: String.t(), sha :: String.t()],
             {:ok,
              [%{name: String.t(), state: :waits | :passed | :failed, url: String.t() | nil}]}
             | {:error, String.t()},
             doc: "What the host's own checks say of a commit."
  end
end
