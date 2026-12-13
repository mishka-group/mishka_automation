# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.HubMcpAdmin do
  @moduledoc """
  The MCP hub pages' half of `MishkaAutomation.HubMcp` (#188): the reads the list of MCPs is drawn
  from. `:hub_list` reads one site's MCPs, paused ones too, by name, a page at a time;
  `:master_hub_list` every site's, for a master on All sites.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource

  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  actions do
    read :hub_list do
      description "One site's MCPs, paused ones too, by name, a page at a time."
      prepare build(sort: [name: :asc, id: :asc])

      pagination offset?: true,
                 keyset?: true,
                 countable: true,
                 default_limit: 20,
                 required?: false
    end

    read :master_hub_list do
      description "Every site's MCPs: a master on All sites."
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      prepare build(sort: [name: :asc, id: :asc])

      pagination offset?: true,
                 keyset?: true,
                 countable: true,
                 default_limit: 20,
                 required?: false
    end
  end
end
