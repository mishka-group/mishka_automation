# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.DurableRecord do
  @moduledoc """
  The table `Jido.Persistence.Ecto` keeps its records in: one row for each binary key, its value
  and a private write token. Jido reads and writes it through the repo, as its own Ecto schema;
  it is an Ash resource so `mix ash.codegen` makes the table, never a hand-written migration
  (ADR 0004).

  Nothing reads it through Ash: its policy refuses every actor. The pages read `Run`, `StepRun`
  and `Wait` rows, which the engine writes from what Jido reports.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias MishkaAutomation.Resources.Types.Bytes

  postgres do
    table "mishka_automation_durable_records"
    repo Application.compile_env!(:mishka_cms_core, :repo)
  end

  actions do
    defaults [:read]
  end

  policies do
    policy always() do
      access_type :strict
      forbid_if always()
    end
  end

  attributes do
    attribute :key, Bytes, primary_key?: true, allow_nil?: false
    attribute :value, Bytes
    attribute :write_token, Bytes
  end
end
