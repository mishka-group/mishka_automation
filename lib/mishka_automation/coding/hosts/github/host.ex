# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Hosts.GitHub do
  @moduledoc """
  GitHub as a code host (`MishkaAutomation.Coding.Host`, #24): github.com, or a GitHub Enterprise
  Server by the address of the connection. It signs in with a connection of the kind `github`
  (`MishkaAutomation.Coding.Hosts.GitHub.Token`).

  A pull request is opened by `MishkaAutomation.Coding.Hosts.GitHub.Proposal`, here and in the step
  `github.pull_request`. The checks it reads are commit statuses: GitHub shows a fine-grained token
  no check runs.
  """

  use MishkaAutomation.Coding.Host,
    key: "github",
    label: "GitHub",
    summary: "Repositories, issues and pull requests on GitHub.",
    connection_kind: "github"

  alias MishkaAutomation.Coding.Host
  alias MishkaAutomation.Coding.Hosts.GitHub.{Api, Proposal, Repository}

  @impl Host
  def repositories(connection, search, page),
    do: asked(connection, &Repository.page(&1, search, page))

  @impl Host
  def address(connection, repository) do
    with {:error, %{message: sentence}} <- Repository.address(connection, repository),
         do: {:error, sentence}
  end

  @impl Host
  def work(connection, repository, reference),
    do: asked(connection, &Repository.work(&1, repository, reference))

  @impl Host
  def commit(connection, repository, ref),
    do: asked(connection, &Repository.commit(&1, repository, ref))

  @impl Host
  def propose(connection, repository, proposal) do
    with {:ok, opened} <- asked(connection, &Proposal.open(&1, repository, proposal)),
         do: {:ok, Map.take(opened, [:number, :url])}
  end

  @impl Host
  def statuses(connection, repository, sha),
    do: asked(connection, &Repository.statuses(&1, repository, sha))

  defp asked(connection, question) do
    with {:ok, client} <- Api.open(connection),
         {:ok, answer} <- question.(client) do
      {:ok, answer}
    else
      {:error, %{message: sentence}} -> {:error, sentence}
    end
  end
end
