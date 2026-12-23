# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Hosts.GitHub.PullRequestSetup do
  @moduledoc """
  The Setup of an Open a pull request step (`MishkaAutomation.Coding.Hosts.GitHub.PullRequest`):
  the site's GitHub connections by name, then the repositories the chosen one reaches, searched and
  a page at a time (`MishkaAutomation.Coding.Hosts.GitHub.RepositoryPicker`, read off the page's
  process by `MishkaAutomation.Coding.Hosts.GitHub.PickerHandler`), then the branch, the tree and
  the words of the pull request. Saved as it is typed (`MishkaAutomation.Builder.Typed`).
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  @behaviour MishkaAutomation.Builder.SetupForm

  alias MishkaAutomation.Builder.{AskSetup, SetupForm, Typed}

  alias MishkaAutomation.Coding.Hosts.GitHub.{
    PickerHandler,
    PullRequest,
    PullRequestSetup,
    RepositoryPicker
  }

  alias MishkaAutomation.Shapes

  @texts ~w(connection repository branch tree base title body issue)

  mishka_gervaz do
    form do
      identity do
        name :github_pull_request_setup
      end

      source do
        actions do
          create :keep
          read :read
        end

        access :update, false
      end

      fields do
        field :connection, :select do
          live_errors true
          readonly &AskSetup.looking?/1
          options &PullRequestSetup.connections/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Connection") end
            placeholder fn -> dgettext("mishka_gervaz", "Pick a GitHub connection") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The site's connections of the kind \"A GitHub token\". Add one in Settings, Connections."
              )
            end
          end
        end

        field :repository, :relation do
          mode :search
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Repository") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the repositories by name") end

            empty_text fn ->
              dgettext("mishka_gervaz", "None by that name. Write the whole owner/name.")
            end
          end
        end

        field :branch, :text do
          live_errors true
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Pushed branch") end
            placeholder "{{steps.task.branch}}"
          end
        end

        field :tree, :text do
          live_errors true
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Tree the checks ran on") end
            placeholder "{{steps.task.tree}}"

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The pull request opens only when the pushed branch holds exactly this tree."
              )
            end
          end
        end

        field :base, :text do
          live_errors true
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Goes into") end

            placeholder fn ->
              dgettext("mishka_gervaz", "The repository's own first branch")
            end
          end
        end

        field :title, :text do
          live_errors true
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Title") end
          end
        end

        field :body, :textarea do
          live_errors true
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "What it says") end
            rows 5

            description fn ->
              dgettext(
                "mishka_gervaz",
                "It tells nobody and closes nothing: an @name or a \"fixes #12\" in it is plain text on GitHub."
              )
            end
          end
        end

        field :issue, :text do
          live_errors true
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Issue it closes") end
            placeholder "12"

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Its number or its address. GitHub closes it when the pull request is merged."
              )
            end
          end
        end

        field :draft, :toggle do
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Open it as a draft") end
          end
        end
      end

      hooks do
        on_validate &Typed.changed/2
      end

      data_loader do
        relation RepositoryPicker
      end

      events do
        relation PickerHandler
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :keep do
      accept :*
      manual Typed.Kept
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :connection, :string, public?: true
    attribute :repository, :string, public?: true
    attribute :branch, :string, public?: true
    attribute :tree, :string, public?: true
    attribute :base, :string, public?: true
    attribute :title, :string, public?: true
    attribute :body, :string, public?: true
    attribute :issue, :string, public?: true
    attribute :draft, :boolean, public?: true, default: true
  end

  @doc """
  The connections the form offers, `{name, name}`
  (`MishkaAutomation.Coding.Hosts.GitHub.PullRequest.connections/1`), with the one the step names
  when it is none of them, so the box shows what is saved.
  """
  @spec connections(map()) :: [{String.t(), String.t()}]
  def connections(%{defaults: %{site_id: _site_id, actor: _actor} = defaults}) do
    offered = PullRequest.connections(defaults)

    case Map.get(defaults, :connection) do
      name when is_binary(name) and name != "" ->
        Enum.uniq_by(offered ++ [{not_offered(name), name}], &elem(&1, 1))

      _none ->
        offered
    end
  end

  def connections(_state), do: []

  defp not_offered(name),
    do: dgettext("mishka_gervaz", "{$name} (not one you may choose here)", name: name)

  @impl SetupForm
  def values(settings) do
    settings = Shapes.to_data(settings)

    @texts
    |> Map.new(&{String.to_existing_atom(&1), settings[&1]})
    |> Map.put(:draft, settings["draft"] != false)
  end

  @impl SetupForm
  @doc "One op a setting the browser sent, so what it did not send stays."
  def ops(step_id, values, _defaults) do
    texts =
      for name <- @texts,
          is_map_key(values, name),
          do: SetupForm.put(step_id, name, text(values[name]))

    case values do
      %{"draft" => draft} ->
        texts ++ [SetupForm.put(step_id, "draft", draft in [true, "true", "on"])]

      _unsent ->
        texts
    end
  end

  defp text(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      _written -> value
    end
  end

  defp text(_none), do: nil

  @impl SetupForm
  def picks, do: [:repository]

  @impl SetupForm
  def value_keys, do: ~w(branch tree title body issue)
end
