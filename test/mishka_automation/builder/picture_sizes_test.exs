# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.PictureSizesTest do
  @moduledoc "How wide a picture is drawn, read from its classes and the grid around it (`PictureSizes`)."
  use ExUnit.Case, async: true

  alias MishkaAutomation.Builder.PictureSizes

  doctest PictureSizes

  for {own, around, sizes} <- [
        {"size-16", nil, "4rem"},
        {"w-[18rem] md:w-[50vw]", nil, "(min-width: 768px) 50vw, 18rem"},
        {"w-1/2", nil, "50vw"},
        {"w-full max-w-sm", nil, "min(100vw, 24rem)"},
        {"w-2.5", nil, "0.625rem"},
        {"w-full", "grid grid-cols-2 lg:grid-cols-4", "(min-width: 1024px) 25vw, 50vw"},
        {"w-64 md:w-full", nil, "(min-width: 768px) 100vw, 16rem"},
        {"hover:w-64 dark:w-10 group-hover:sm:w-4", nil, "100vw"},
        {"w-auto h-10 w-screen", "grid-cols-[1fr_2fr]", "100vw"},
        {"absolute inset-0 size-full", "relative", "100vw"}
      ] do
    test "#{inspect(own)} in #{inspect(around)}" do
      assert PictureSizes.of(unquote(own), unquote(around)) == unquote(sizes)
    end
  end
end
