# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Machines.DownloadTest do
  use ExUnit.Case, async: true

  alias MishkaAutomation.Coding.Dispatch.Ready
  alias MishkaAutomation.Coding.Machines.Download

  doctest Download

  @files "https://github.com/mishka-group/mishka_automation/releases/download/runner-v1.2.3"

  test "both files come from the release of that version, for the processor it runs on" do
    assert ["cd ~", "curl -fLO " <> file, "curl -fLO " <> sums] =
             "1.2.3" |> Download.of() |> Map.fetch!(:get) |> String.split("\n")

    assert file == "#{@files}/mishka-runner-1.2.3-linux-$(uname -m).tar.gz"
    assert sums == "#{@files}/SHA256SUMS"
  end

  test "nothing is unpacked before the checksum was right" do
    %{unpack: unpack} = Download.of("1.2.3")

    assert unpack =~
             ~r/\Asha256sum --check --ignore-missing SHA256SUMS &&\n +tar -xzf .+ &&\n +mkdir .+ &&\n +ln /
  end

  test "the release the pages offer is one this site takes work with" do
    offered = Application.get_env(:mishka_automation, :runner_release) || "1000.0.0"
    refute Ready.old_runner?(%{version: offered})
  end
end
