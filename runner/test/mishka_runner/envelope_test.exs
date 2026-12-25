# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.EnvelopeTest do
  use ExUnit.Case, async: true

  alias MishkaRunner.{Envelope, Pairing}
  alias MishkaRunner.Test.StandInSite

  @fixture Path.expand("../../../test/fixtures/coding/envelope.json", __DIR__)

  setup do
    site = StandInSite.new()
    %{site: site, now: System.os_time(:second)}
  end

  defp open(site, work, now, used \\ []),
    do: work |> strings() |> Envelope.open(site.pairing, now, &(&1 in used))

  defp strings(%{} = work),
    do: Map.new(work, fn {key, value} -> {to_string(key), value} end)

  defp strings(list) when is_list(list), do: Enum.map(list, &strings/1)
  defp strings(value), do: value

  test "the envelope both sides are tested against opens" do
    fixture = @fixture |> File.read!() |> JSON.decode!()
    sent = JSON.decode!(fixture["body"])

    pairing = %Pairing{
      site: "https://site.test",
      machine: sent["machine"],
      name: "desk",
      key: "key",
      public_key: Base.decode64!(fixture["public_key"])
    }

    assert {:ok, envelope} =
             Envelope.open(fixture, pairing, sent["ends"], fn _number -> false end)

    for {name, value} <- sent,
        do: assert(strings(Map.fetch!(envelope, String.to_existing_atom(name))) == value)
  end

  test "work without a repository, a model or prices opens, half a repository does not",
       context do
    %{site: site, now: now} = context
    none = [repository: nil, base: nil, branch: nil]

    bare = none ++ [model: nil, models: [], prices: []]

    assert {:ok, %Envelope{repository: nil, model: nil, models: [], prices: []}} =
             open(site, StandInSite.work(site, bare), now)

    for half <- [[repository: nil], [base: nil], [branch: nil], [repository: nil, base: nil]],
        do: assert(open(site, StandInSite.work(site, half), now) == {:error, :unreadable})
  end

  test "work for this machine opens", %{site: site, now: now} do
    assert {:ok, %Envelope{prompt: "work on it", session: nil}} =
             open(site, StandInSite.work(site), now)
  end

  test "the site's tools are at an https:// address, or on this machine", context do
    for hub <-
          ~w(https://site.test/mcp/dev http://localhost:4030/mcp/dev) ++
            ~w(http://site-a.localhost:4030/mcp http://127.0.0.1/mcp http://[::1]:4030/mcp),
        do:
          assert(
            {:ok, %Envelope{hub: ^hub}} =
              open(context.site, StandInSite.work(context.site, hub: hub), context.now)
          )
  end

  test "a changed body, another key's signature and none at all are not signed", context do
    %{site: site, now: now} = context
    work = StandInSite.work(site)
    other = StandInSite.new()

    for wrong <- [
          %{work | body: String.replace(work.body, "work on it", "work on me")},
          %{work | body: work.body <> " "},
          %{work | signature: StandInSite.sign(work.body, other.private_key)},
          %{work | signature: Base.encode64("short")},
          %{work | signature: "not base64"},
          Map.delete(work, :signature),
          %{}
        ],
        do: assert(open(site, wrong, now) == {:error, :unsigned})
  end

  test "another machine's work, late work and a used number are refused", context do
    %{site: site, now: now} = context

    assert open(site, StandInSite.work(site, machine: StandInSite.id()), now) ==
             {:error, :other_machine}

    assert {:ok, _envelope} = open(site, StandInSite.work(site, ends: now), now)
    assert open(site, StandInSite.work(site, ends: now - 1), now) == {:error, :late}

    number = StandInSite.id()
    assert open(site, StandInSite.work(site, number: number), now, [number]) == {:error, :used}
  end

  test "signed work with a field that is not what it should be is refused", context do
    %{site: site, now: now} = context

    for wrong <- [
          [task: "../../home"],
          [attempt: 0],
          [kind: "delete"],
          [session: "--dangerously-skip-permissions"],
          [repository: "http://code.test/shop"],
          [repository: "ext::sh -c id"],
          [repository: "https://me:secret@code.test/shop"],
          [base: "--upload-pack=id"],
          [branch: "-f"],
          [branch: "a..b"],
          [prompt: "  "],
          [minutes: 1.5],
          [dollars: -1],
          [hosts: "all"],
          [hosts: ["*.hex.pm"]],
          [hosts: ["127.0.0.1"]],
          [hosts: ["localhost"]],
          [hosts: ["hex.pm:80"]],
          [hub: "file:///etc/passwd"],
          [hub: "http://site.test/mcp/dev"],
          [hub: "http://localhost.site.test/mcp"],
          [hub: "http://localhost@site.test/mcp"],
          [ends: "soon"],
          [model: "--dangerous"],
          [model: "a model"],
          [models: "all"],
          [prices: [%{model: "m", in: -1, out: 1}]],
          [prices: [%{model: "m", in: 1}]]
        ] do
      assert {wrong, open(site, StandInSite.work(site, wrong), now)} ==
               {wrong, {:error, :unreadable}}
    end
  end
end
