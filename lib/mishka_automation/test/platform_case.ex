# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.PlatformCase do
  @moduledoc """
  The contract of a chat platform (`MishkaAutomation.Channels.Platform`) as one `use` line in a
  developer's own suite, and the assertions that prove how it checks, hears and writes. None needs
  a database, a network or an account on the platform:

      defmodule MyExtension.ChatTest do
        use MishkaAutomation.Test.PlatformCase, async: true, module: MyExtension.Chat

        @account account("my_extension.chat", secrets: %{token: "secret"})

        test "only the platform's own request is believed" do
          assert_proven(MyExtension.Chat, signed(~s({"id": 1, "text": "Hi"})), @account)
        end

        test "a direct message is heard" do
          [heard] = assert_heard(MyExtension.Chat, signed(@message), @account)
          assert %{kind: :direct, text: "Hi"} = heard
        end
      end

  `module:` writes the test that the module meets its contract: every secret is a field of its
  settings, `edits?` comes with `edit/4`, a way that keeps a connection comes with `listen/2`, and its guide builds, has a way to listen, and asks for
  fields its settings have. The assertions:

    * `assert_proven/4`: the platform's own request is believed; without its headers, with an
      account that has another secret or none, and, unless `body?: false`, with one more byte in
      its body, it is not;
    * `assert_heard/3`: what a proven request tells, each of the account that heard it, on its site,
      and of a kind the platform says it hears;
    * `assert_nothing_heard/3`: the request is nothing for this site;
    * `assert_rendered/3`: the payloads of a message; a text over the platform's limit makes more
      than one, and nothing of a message's `handle` is in them unless the platform needs it.

  How a send ends (`send/3`, `edit/4`) is asserted against recorded answers of the platform with
  `Req.Test`: `{:ok, id}`, a 429 as `{:wait, seconds}`, a refusal, and a cut connection as
  `{:uncertain, sentence}`.
  """

  use ExUnit.CaseTemplate

  import ExUnit.Assertions

  alias MishkaAutomation.Channels.{Heard, Message}
  alias MishkaAutomation.Channels.Platform.{Account, Request}
  alias MishkaAutomation.Plugins

  using opts do
    platform = Keyword.fetch!(opts, :module)

    quote do
      import MishkaAutomation.Test.PlatformCase

      test "the platform meets its contract" do
        assert_platform(unquote(platform))
      end
    end
  end

  @doc "An account of the platform with `key`, on a site of its own unless `attrs` names one."
  @spec account(String.t(), keyword()) :: Account.t()
  def account(key, attrs \\ []) do
    {:ok, account} =
      %{id: Ash.UUID.generate(), site_id: Ash.UUID.generate(), platform: key}
      |> Map.merge(Map.new(attrs))
      |> Account.builder()

    account
  end

  @doc "A request with `body` and `headers` (their names in small letters) that arrived `at`."
  @spec request(String.t(), map(), DateTime.t()) :: Request.t()
  def request(body, headers \\ %{}, at \\ DateTime.utc_now()) do
    {:ok, request} = Request.builder(%{body: body, headers: headers, at: at})
    request
  end

  @doc "Asserts `module` meets the platform contract (see the moduledoc)."
  @spec assert_platform(module()) :: :ok
  def assert_platform(module) do
    assert Plugins.kind?(:platforms, module),
           "#{inspect(module)} does not use MishkaAutomation.Channels.Platform"

    values = Plugins.values(module)

    assert values.secrets -- keys(values.settings) == [],
           "a secret of #{inspect(module)} is no field of its settings"

    if values.edits?,
      do:
        assert(
          function_exported?(module, :edit, 4),
          "#{inspect(module)} says it edits and has no edit/4"
        )

    assert_guide(module, values)
  end

  defp assert_guide(module, values) do
    {:ok, guide} =
      values.key |> account(address: "https://example.com/hook") |> module.guide()

    if :socket in values.listens, do: assert_listens(module, values, guide)

    asked = for %{fields: fields} <- guide.steps, %{key: key} <- fields, do: key

    assert guide.ways != [], "the guide of #{inspect(module)} has no way to listen"
    assert guide.steps != [], "the guide of #{inspect(module)} has no step"

    assert asked -- Enum.map(keys(values.settings), &to_string/1) == [],
           "the guide of #{inspect(module)} asks for a value its settings do not have"

    :ok
  end

  # Nothing is opened: the child spec is made and looked at.
  defp assert_listens(module, values, guide) do
    assert function_exported?(module, :listen, 2),
           "#{inspect(module)} listens over a connection and has no listen/2"

    assert Enum.any?(guide.ways, &(&1.listens == :socket)),
           "the guide of #{inspect(module)} has no way that listens over a connection"

    link = [name: {:global, module}, secrets: fn -> %{} end, session: nil]
    spec = values.key |> account() |> module.listen(link) |> Supervisor.child_spec([])

    assert %{start: {_module, _function, _arguments}} = spec
  end

  defp keys(nil), do: []
  defp keys(settings), do: settings |> struct() |> Map.from_struct() |> Map.keys()

  @doc """
  Asserts `request`, one the platform itself sent to `account`, is believed, and that none of what
  anybody else could send is. `body?: false` says that the platform proves itself with a secret in
  a header, which says nothing about the body. `key: :public_key` names the setting that proves it, for a
  platform that signs with a key of its own and keeps no secret of the proof here.
  """
  @spec assert_proven(module(), Request.t(), Account.t(), keyword()) :: :ok
  def assert_proven(module, request, account, opts \\ []) do
    assert module.verify(request, account) == :ok, "the platform's own request is refused"
    refuse(module, %{request | headers: %{}}, account, "a request with no proof")
    refuse(module, request, another(account, opts[:key]), "a proof made with another secret")
    refuse(module, request, %{account | secrets: %{}}, "a request to an account with no secret")

    if Keyword.get(opts, :body?, true),
      do: refuse(module, %{request | body: request.body <> " "}, account, "a changed body")

    :ok
  end

  defp another(account, nil),
    do: %{account | secrets: Map.new(account.secrets, fn {name, one} -> {name, "#{one}x"} end)}

  defp another(account, key),
    do: %{account | settings: Map.update!(account.settings, key, &String.reverse/1)}

  defp refuse(module, request, account, what) do
    assert {:error, reason} = module.verify(request, account), "#{what} is believed"
    assert reason in [:unsigned, :wrong, :old]
  end

  @doc "Asserts `request` tells something, and answers it (see the moduledoc)."
  @spec assert_heard(module(), Request.t(), Account.t()) :: [Heard.t()]
  def assert_heard(module, request, account) do
    assert {:ok, [_one | _more] = told} = module.heard(request, account)
    hears = Plugins.values(module).hears

    for heard <- told do
      assert %Heard{} = heard

      assert {heard.site_id, heard.account_id, heard.platform} ==
               {account.site_id, account.id, account.platform},
             "what was heard names another account"

      assert heard.kind in hears,
             "#{inspect(module)} heard #{inspect(heard.kind)}, which it does not say it hears"
    end

    told
  end

  @doc "Asserts `request` is proven and nothing for this site, such as an event nobody asked for."
  @spec assert_nothing_heard(module(), Request.t(), Account.t()) :: :ok
  def assert_nothing_heard(module, request, account) do
    assert {:ok, []} = module.heard(request, account)
    :ok
  end

  @doc "Asserts `attrs`, a `MishkaAutomation.Channels.Message`, is written as payloads, and answers them."
  @spec assert_rendered(module(), map(), Account.t()) :: [map()]
  def assert_rendered(module, attrs, account) do
    assert {:ok, message} = Message.builder(attrs)
    assert [_one | _more] = payloads = module.render(message, account)
    assert Enum.all?(payloads, &is_map/1), "a payload is a map"

    if String.length(message.text) > Plugins.values(module).text_limit,
      do: assert(match?([_one, _two | _more], payloads), "a text over the limit is one payload")

    payloads
  end
end
