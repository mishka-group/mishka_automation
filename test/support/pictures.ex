# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Pictures do
  @moduledoc """
  Pictures of a site's media library for the tests of an AI step that looks at one
  (`MishkaAutomation.AI.Picture`), and the models that read them, on a stand-in of Anthropic's API.
  """

  import MishkaAutomation.Test.Knowledge, only: [media_file!: 4]

  alias MishkaAutomation.Test.AI

  @fixtures "test/fixtures/media"

  @doc """
  The picture `name` of `test/fixtures/media` in the media library of `site`: `blue-mug.png`, a mug on a
  table, or `turning.gif`, which moves. Nobody described it.
  """
  @spec picture_file!(map(), String.t()) :: Ash.Resource.Record.t()
  def picture_file!(site, name \\ "blue-mug.png") do
    bytes = @fixtures |> Path.join(name) |> File.read!()
    media_file!(site, name, bytes, type: :images, description: nil)
  end

  @doc """
  A model that reads pictures, set for the job Fast and cheap: what `MishkaAutomation.Test.Ready`
  needs of a site. `opts` are `turns`, the answers of its stand-in, and those of
  `MishkaAutomation.Test.AI.provider!/2`.
  """
  @spec seeing!(map(), map(), keyword()) :: map()
  def seeing!(site, admin, opts \\ []) do
    {turns, opts} = Keyword.pop(opts, :turns, [])
    stand_in = AI.stand_in!(turns)

    %{models: models} =
      AI.provider!(
        stand_in,
        Keyword.merge(
          [
            actor: admin,
            tenant: site.id,
            kind: "anthropic",
            models: ["claude-haiku-5-5"],
            job: "fast_cheap",
            fallback: false
          ],
          opts
        )
      )

    %{stand_in: stand_in, models: models}
  end

  @doc "The parts of the one message the model was sent: `{the pictures, the text}`."
  @spec shown(map()) :: {[map()], String.t()}
  def shown(ctx) do
    %{body: %{"messages" => [%{"content" => parts}]}} = AI.assert_asked(ctx.stand_in)
    {pictures, [%{"text" => text}]} = Enum.split_with(parts, &(&1["type"] == "image"))
    {pictures, text}
  end
end
