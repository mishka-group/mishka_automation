# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.ProviderLimitsForm do
  @moduledoc """
  The Limits tab of one model provider's page (#73, #265): one gervaz form over a resource with no
  table, its six fields as the board draws them, three to a row:

    * **Requests a minute** (1 to 100,000) and **Tokens a minute** (1,000 to 100,000,000, in and out
      together), counted before each call, each server its share of them
      (`MishkaAutomation.Helpers.NodeTable.share/2`, as the page says under the form);
    * **At most, a month (USD)** (0 to 100,000, 0: no cap of its own) and **When the cap is
      reached** (use the job's fallback, stop the step and tell its owner, or ask the site owner
      with a card), read after the budgets of workflows (#272);
    * **A call may take (seconds)** (5 to 900), the call's timeout, and **Tries after a failure**
      (0 to 5).

  The page opens it with the provider's limits in `defaults` (`MishkaAutomation.Settings.Providers.limits/1`:
  the saved ones, else its kind's defaults, `MishkaAutomation.ModelProvider.defaults/1`). A number
  that is not whole says "A whole number is needed." under its field, one out of its range
  "Between 5 and 900 seconds.", as the board writes them; then nothing is saved. Saving goes
  through `MishkaAutomation.Settings.Providers.save_limits/4` as the person.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Helpers.NodeTable

  @numbers [:rpm, :tpm, :cap, :timeout, :tries]

  mishka_gervaz do
    form do
      identity do
        name :provider_limits
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :limits do
          fields [:opened, :provider, :rpm, :tpm, :cap, :at_cap, :timeout, :tries]

          ui do
            columns 3
          end
        end
      end

      fields do
        field :opened, :hidden

        field :provider, :hidden

        field :rpm, :text do
          required true
          live_errors true

          ui do
            label fn -> dgettext("mishka_gervaz", "Requests a minute") end
            description fn -> dgettext("mishka_gervaz", "More than this wait in a queue.") end
          end
        end

        field :tpm, :text do
          required true
          live_errors true

          ui do
            label fn -> dgettext("mishka_gervaz", "Tokens a minute") end
            description fn -> dgettext("mishka_gervaz", "In and out together.") end
          end
        end

        field :cap, :text do
          required true
          live_errors true

          ui do
            label fn -> dgettext("mishka_gervaz", "At most, a month (USD)") end
            description fn -> dgettext("mishka_gervaz", "0 means no cap of its own.") end
          end
        end

        field :at_cap, :select do
          default "fallback"
          options &MishkaAutomation.Settings.Providers.at_cap_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "When the cap is reached") end

            description fn ->
              dgettext("mishka_gervaz", "The budgets of workflows still apply first.")
            end
          end
        end

        field :timeout, :text do
          required true
          live_errors true

          ui do
            label fn -> dgettext("mishka_gervaz", "A call may take (seconds)") end
            description fn -> dgettext("mishka_gervaz", "Then it counts as failed.") end
          end
        end

        field :tries, :text do
          required true
          live_errors true

          ui do
            label fn -> dgettext("mishka_gervaz", "Tries after a failure") end
            description fn -> dgettext("mishka_gervaz", "Waiting longer each time. 0 to 5.") end
          end
        end
      end

      hooks do
        on_error &MishkaAutomationWeb.Meanwhile.on_error/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      description "Saves the limits of one model provider of the site: requests and tokens a minute, the monthly cap and what happens at it, a call's time and its tries."
      accept [:opened, :provider, :at_cap | @numbers]
      validate MishkaAutomation.Settings.ProviderLimitsForm.Rules
      manual MishkaAutomation.Settings.ProviderLimitsForm.Save
    end
  end

  multitenancy do
    strategy :context
    global? true
  end

  attributes do
    uuid_primary_key :id

    attribute :opened, :string do
      public? true
      constraints trim?: false, max_length: 5_000
      description "What was kept when the form opened (`MishkaAutomation.Meanwhile`)."
    end

    attribute :provider, :string, public?: true, allow_nil?: false

    attribute :rpm, :string, public?: true, constraints: [trim?: true, max_length: 20]
    attribute :tpm, :string, public?: true, constraints: [trim?: true, max_length: 20]
    attribute :cap, :string, public?: true, constraints: [trim?: true, max_length: 20]
    attribute :timeout, :string, public?: true, constraints: [trim?: true, max_length: 20]
    attribute :tries, :string, public?: true, constraints: [trim?: true, max_length: 20]

    attribute :at_cap, :string, public?: true, default: "fallback"
  end

  @doc """
  The line under the form: each of `servers` servers (nodes, those this one sees) counts its own
  calls, so each takes its part of the `rpm` and `tpm` of `limits`.
  """
  @spec shared_out(map(), pos_integer()) :: String.t()
  def shared_out(%{"rpm" => rpm}, servers \\ NodeTable.nodes()) do
    gettext(
      ".input {$servers :number}\n.match $servers\none {{Requests and tokens a minute are counted on each server. One server runs now, so it may use all of them.}}\n* {{Requests and tokens a minute are counted on each server. With {$servers} servers, each takes {$share :number} of the {$rpm :number} requests a minute.}}",
      servers: servers,
      share: NodeTable.share(rpm, servers),
      rpm: rpm
    )
  end

  @doc "The typed limits of `changeset`, by their names as strings."
  @spec typed(Ash.Changeset.t()) :: map()
  def typed(changeset),
    do:
      Map.new(
        [:at_cap | @numbers],
        &{to_string(&1), Ash.Changeset.get_attribute(changeset, &1)}
      )
end

defmodule MishkaAutomation.Settings.ProviderLimitsForm.Rules do
  @moduledoc """
  The rules of `MishkaAutomation.Settings.ProviderLimitsForm`
  (`MishkaAutomation.Settings.Providers.checked_limits/1`): each field that is not right gets its
  sentence under it.
  """
  use Ash.Resource.Validation

  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.Settings.{ProviderLimitsForm, Providers}

  @impl true
  def validate(changeset, _opts, _context) do
    case changeset |> ProviderLimitsForm.typed() |> Providers.checked_limits() do
      {:ok, _limits} ->
        :ok

      {:error, refusals} ->
        {:error,
         Enum.map(refusals, fn {field, sentence} ->
           InvalidAttribute.exception(field: field, message: sentence)
         end)}
    end
  end
end

defmodule MishkaAutomation.Settings.ProviderLimitsForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Settings.ProviderLimitsForm` for its site
  (`MishkaAutomation.Helpers.FormSite`) through `MishkaAutomation.Settings.Providers.save_limits/4`.
  """
  use Ash.Resource.ManualCreate

  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.Helpers.FormSite
  alias MishkaAutomation.Meanwhile
  alias MishkaAutomation.Settings.{ProviderLimitsForm, Providers}

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    provider = Ash.Changeset.get_attribute(changeset, :provider)

    opened = Ash.Changeset.get_attribute(changeset, :opened)

    with {:ok, site_id} <- FormSite.of(changeset.tenant, actor),
         {:ok, mine} <-
           Meanwhile.mine(
             opened,
             by_field(ProviderLimitsForm.typed(changeset)),
             now(site_id, provider)
           ),
         {:ok, _row} <- Providers.save_limits(actor, site_id, provider, by_name(mine)) do
      {:ok, struct(changeset.resource, %{id: Ash.UUID.generate(), provider: provider})}
    else
      {:error, [%InvalidAttribute{} | _more] = crossed} ->
        {:error, crossed}

      {:error, [_ | _] = refusals} ->
        {:error,
         Ash.Error.Invalid.exception(
           errors:
             Enum.map(refusals, fn {field, sentence} ->
               InvalidAttribute.exception(field: field, message: sentence)
             end)
         )}

      {:error, sentence} when is_binary(sentence) ->
        {:error, InvalidAttribute.exception(field: :rpm, message: sentence)}

      _refused ->
        {:error, Ash.Error.Forbidden.exception([])}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}

  defp now(site_id, provider) do
    case Providers.find(site_id, provider) do
      nil -> %{}
      found -> found |> Providers.limits() |> by_field()
    end
  end

  defp by_field(limits),
    do: Map.new(limits, fn {name, value} -> {String.to_existing_atom(name), value} end)

  defp by_name(limits),
    do: Map.new(limits, fn {name, value} -> {to_string(name), Meanwhile.text(value)} end)
end
