# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.HttpConnectionTest do
  @moduledoc """
  An HTTP step names a connection instead of holding a secret: its settings refuse a header that
  carries one, take a path under a connection's address, and the builder's Setup offers the site's
  connections that are sent, by name.
  """
  use MishkaAutomation.DataCase, async: true

  alias MishkaAutomation.StepTypes.Http

  setup do
    site = create_site!()

    admin =
      create_user_with_permissions!(["admin:dashboard:automation:settings"], site_id: site.id)

    %{site: site, admin: admin, opts: [actor: admin, tenant: site.id]}
  end

  defp create(ctx, attrs) do
    %{
      name: "Warehouse API",
      kind: "api_key",
      base_url: "https://api.shipping.example",
      secret: "a-long-secret-1"
    }
    |> Map.merge(attrs)
    |> MishkaAutomation.create_connection(ctx.opts)
  end

  test "the builder offers the site's connections that are sent, by name", ctx do
    {:ok, _api} = create(ctx, %{})
    {:ok, _hook} = create(ctx, %{name: "Help desk", kind: "webhook_secret"})

    keys = Http.setup_keys(%{site_id: ctx.site.id, actor: ctx.admin})
    [connection | rest] = keys

    assert connection[:name] == :connection
    assert connection[:type] == :select
    assert Enum.map(connection[:options], &elem(&1, 1)) == ["", "Warehouse API"]
    assert Enum.any?(rest, &(&1[:name] == :url))

    assert Http.setup_keys(%{site_id: nil, actor: ctx.admin})
           |> hd()
           |> Keyword.get(:options)
           |> length() == 1
  end

  test "an http step keeps no secret in its settings", _ctx do
    assert {:error, [%{message: message} | _]} =
             Http.Settings.builder(%{
               "url" => "https://api.example/x",
               "headers" => %{"Authorization" => "Bearer abc"}
             })

    assert message =~ "Save it as a connection"

    assert {:ok, %{connection: "Warehouse API", url: "/orders"}} =
             Http.Settings.builder(%{"connection" => "Warehouse API", "url" => "/orders"})

    assert {:error, _path_alone} = Http.Settings.builder(%{"url" => "/orders"})
  end
end
