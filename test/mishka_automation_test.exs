defmodule MishkaAutomationTest do
  use ExUnit.Case
  doctest MishkaAutomation

  test "greets the world" do
    assert MishkaAutomation.hello() == :world
  end
end
