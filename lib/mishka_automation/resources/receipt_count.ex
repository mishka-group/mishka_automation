# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ReceiptCount do
  @moduledoc """
  How many receipts of one operation ended with one status in one hour of a site (#85), kept a year,
  long after the receipts themselves are gone (`MishkaAutomation.Receipt`): counts and the median
  time, never the id of a record or of a person.

  The nightly job of the receipts writes them (`MishkaAutomation.Receipts.Counts.roll_up/2`), in one
  statement a site; nobody else does. The Control room draws them
  (`MishkaAutomationWeb.Control.Receipts.days/3`).

  A count names the permissions its receipts are read by (`visibility`), so it is read by the same
  rule: who may not read a receipt does not learn how many there were
  (`MishkaAutomation.Resources.Checks.ReceiptReader`).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias MishkaAutomation.Resources.Checks.ReceiptReader
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  postgres do
    table "mishka_automation_receipt_counts"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
    end

    custom_indexes do
      index [:hour], all_tenants?: true
    end
  end

  actions do
    read :read do
      description "One site's counts by the hour."
      primary? true
      pagination keyset?: true, required?: false
    end

    read :every_site do
      description "Every site's counts at once: a master on All sites."
      multitenancy :bypass
      validate {TenantContext, require_master: true}
    end
  end

  policies do
    policy action_type(:read) do
      access_type :filter
      authorize_if ReceiptReader
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_primary_key :id

    attribute :hour, :utc_datetime do
      allow_nil? false
      public? true
      description "The start of the hour the receipts finished in, UTC."
    end

    attribute :operation, :string, allow_nil?: false, public?: true

    attribute :status, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: MishkaAutomation.Receipt.statuses()]

    attribute :visibility, {:array, :string}, allow_nil?: false, default: [], public?: true
    attribute :count, :integer, allow_nil?: false, public?: true, constraints: [min: 1]

    attribute :median_us, :integer do
      public? true
      constraints min: 0

      description "The median time of the operation in the hour, in microseconds; nil when none says."
    end
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      public? true
    end
  end

  identities do
    identity :one_an_hour, [:hour, :operation, :status, :visibility]
  end
end
