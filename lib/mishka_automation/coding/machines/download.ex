# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Machines.Download do
  @moduledoc """
  The released runner a person downloads (#24, `docs/coding.md`, "A release of the runner"). One value says which
  one it is, or that there is none:

      config :mishka_automation, runner_release: "0.0.1"

  While it is nil every page says that nothing is released and shows no command. A release has a
  file for each processor, named as `uname -m` names it, and `SHA256SUMS` beside them.
  """

  @repository "https://github.com/mishka-group/mishka_automation"

  @typedoc """
  The commands of a release for a terminal: `get` downloads it, `unpack` checks it, unpacks it and names it
  `mishka-runner`, in a folder of its own version; `guide` is the address of what comes next, as it is written
  now and not as it was at the release.
  """
  @type t :: %{version: String.t(), get: String.t(), unpack: String.t(), guide: String.t()}

  @doc "The released runner, nil while there is none."
  @spec released() :: t() | nil
  def released, do: :mishka_automation |> Application.get_env(:runner_release) |> of()

  @doc """
  The commands for the release `version`.

      iex> MishkaAutomation.Coding.Machines.Download.of("1.2.3").get
      ...> |> String.split("/")
      ...> |> List.last()
      "SHA256SUMS"

      iex> MishkaAutomation.Coding.Machines.Download.of(nil)
      nil
  """
  @spec of(String.t() | nil) :: t() | nil
  def of(nil), do: nil

  def of(version) do
    files = "#{@repository}/releases/download/runner-v#{version}"
    folder = "mishka-runner-#{version}"
    file = "#{folder}-linux-$(uname -m).tar.gz"

    %{
      version: version,
      get: "cd ~\ncurl -fLO #{files}/#{file}\ncurl -fLO #{files}/SHA256SUMS",
      unpack:
        Enum.join(
          [
            "sha256sum --check --ignore-missing SHA256SUMS &&",
            "  tar -xzf #{file} &&",
            "  mkdir -p ~/.local/bin &&",
            "  ln -sfn ~/#{folder}/bin/mishka-runner ~/.local/bin/mishka-runner",
            ~s(export PATH="$HOME/.local/bin:$PATH")
          ],
          "\n"
        ),
      guide: "#{@repository}/blob/master/docs/coding.md#a-machine-from-nothing"
    }
  end
end
