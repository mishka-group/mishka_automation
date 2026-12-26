# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.SchemaTest do
  use ExUnit.Case, async: true

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.Schema
  alias MishkaAutomation.Schema.Field

  defp shape(fields) do
    {:ok, schema} = Schema.builder(%{"fields" => fields})
    schema
  end

  describe "saving a shape" do
    test "builds nested groups and lists with string names" do
      schema =
        shape([
          %{
            "name" => "title",
            "type" => "string",
            "label" => "Title",
            "required" => true,
            "max" => 80
          },
          %{
            "name" => "address",
            "type" => "group",
            "label" => "Address",
            "fields" => [%{"name" => "city", "type" => "string", "label" => "City"}]
          },
          %{
            "name" => "items",
            "type" => "list",
            "label" => "Items",
            "max" => 5,
            "fields" => [
              %{"name" => "sku", "type" => "string", "label" => "SKU", "required" => true}
            ]
          }
        ])

      assert [%Field{name: "title"}, %Field{fields: [%Field{name: "city"}]}, %Field{type: "list"}] =
               schema.fields
    end

    test "refuses unsafe names, unknown types and unknown keys" do
      assert {:error, _} =
               Schema.builder(%{
                 "fields" => [%{"name" => "Bad Name", "type" => "string", "label" => "x"}]
               })

      assert {:error, _} =
               Schema.builder(%{"fields" => [%{"name" => "a", "type" => "code", "label" => "x"}]})

      assert {:error, _} =
               Schema.builder(%{
                 "fields" => [
                   %{"name" => "a", "type" => "string", "label" => "x", "derives" => "x"}
                 ]
               })
    end

    test "refuses two fields with one name, at any level" do
      twice = %{"name" => "a", "type" => "string", "label" => "A"}
      assert {:error, [%{message: message}]} = Schema.builder(%{"fields" => [twice, twice]})
      assert message =~ "a"

      assert {:error, _} =
               Schema.builder(%{
                 "fields" => [
                   %{"name" => "g", "type" => "group", "label" => "G", "fields" => [twice, twice]}
                 ]
               })
    end

    test "a choice needs unique options, and only a choice has them" do
      assert {:error, _} =
               Schema.builder(%{
                 "fields" => [%{"name" => "c", "type" => "select", "label" => "C"}]
               })

      option = %{"value" => "a", "label" => "A"}

      assert {:error, _} =
               Schema.builder(%{
                 "fields" => [
                   %{
                     "name" => "c",
                     "type" => "select",
                     "label" => "C",
                     "options" => [option, option]
                   }
                 ]
               })

      assert {:error, _} =
               Schema.builder(%{
                 "fields" => [
                   %{"name" => "c", "type" => "string", "label" => "C", "options" => [option]}
                 ]
               })
    end

    test "refuses bounds that cross, or that the type does not have" do
      assert {:error, _} =
               Schema.builder(%{
                 "fields" => [
                   %{"name" => "n", "type" => "integer", "label" => "N", "min" => 5, "max" => 1}
                 ]
               })

      assert {:error, _} =
               Schema.builder(%{
                 "fields" => [%{"name" => "b", "type" => "boolean", "label" => "B", "max" => 1}]
               })
    end

    test "nests at most three levels" do
      leaf = %{"name" => "leaf", "type" => "string", "label" => "Leaf"}

      group = fn inner ->
        %{"name" => "g", "type" => "group", "label" => "G", "fields" => [inner]}
      end

      assert {:ok, _} = Schema.builder(%{"fields" => [group.(group.(leaf))]})

      assert {:error, [%{message: message}]} =
               Schema.builder(%{"fields" => [group.(group.(group.(leaf)))]})

      assert message =~ "3"
    end

    test "a group needs fields, and only a group or list has them" do
      assert {:error, _} =
               Schema.builder(%{
                 "fields" => [%{"name" => "g", "type" => "group", "label" => "G"}]
               })

      assert {:error, _} =
               Schema.builder(%{
                 "fields" => [
                   %{
                     "name" => "s",
                     "type" => "string",
                     "label" => "S",
                     "fields" => [%{"name" => "x", "type" => "string", "label" => "X"}]
                   }
                 ]
               })
    end

    test "a default must pass its own field" do
      assert {:error, [%{message: message}]} =
               Schema.builder(%{
                 "fields" => [
                   %{
                     "name" => "n",
                     "type" => "integer",
                     "label" => "N",
                     "max" => 3,
                     "default" => 9
                   }
                 ]
               })

      assert message =~ "n"
    end
  end

  describe "checking a value" do
    setup do
      schema =
        shape([
          %{
            "name" => "title",
            "type" => "string",
            "label" => "Title",
            "required" => true,
            "max" => 10
          },
          %{
            "name" => "count",
            "type" => "integer",
            "label" => "Count",
            "min" => 1,
            "default" => 1
          },
          %{"name" => "ratio", "type" => "float", "label" => "Ratio"},
          %{"name" => "live", "type" => "boolean", "label" => "Live"},
          %{"name" => "on", "type" => "date", "label" => "On"},
          %{"name" => "site", "type" => "string", "label" => "Site", "format" => "url"},
          %{"name" => "mail", "type" => "string", "label" => "Mail", "format" => "email"},
          %{
            "name" => "tone",
            "type" => "select",
            "label" => "Tone",
            "options" => [
              %{"value" => "calm", "label" => "Calm"},
              %{"value" => "loud", "label" => "Loud"}
            ]
          },
          %{
            "name" => "items",
            "type" => "list",
            "label" => "Items",
            "max" => 2,
            "fields" => [
              %{"name" => "sku", "type" => "string", "label" => "SKU", "required" => true}
            ]
          }
        ])

      %{schema: schema}
    end

    test "a list typed as JSON in one box is read as the list; other text is refused",
         %{schema: schema} do
      assert {:ok, %{"items" => [%{"sku" => "A"}, %{"sku" => "B"}]}} =
               Schema.cast(schema, %{
                 "title" => "T",
                 "items" => ~s( [{"sku": "A"}, {"sku": "B"}] )
               })

      assert {:error, [%{field: "items", message: "Items must be a list of entries."}]} =
               Schema.cast(schema, %{"title" => "T", "items" => "A, B"})

      assert {:error, [%{field: "items.0.sku"} | _]} =
               Schema.cast(schema, %{"title" => "T", "items" => ~s([{"sku": ""}])})
    end

    test "casts form text to each type, keeps string keys and fills defaults", %{schema: schema} do
      assert {:ok, value} =
               Schema.cast(schema, %{
                 "title" => " Hello ",
                 "ratio" => "0.5",
                 "live" => "true",
                 "on" => "2026-11-30",
                 "site" => "https://mishka.tools",
                 "mail" => "a@b.io",
                 "tone" => "calm",
                 "items" => %{"1" => %{"sku" => "B"}, "0" => %{"sku" => "A"}},
                 "unknown" => "dropped"
               })

      assert value == %{
               "title" => "Hello",
               "count" => 1,
               "ratio" => 0.5,
               "live" => true,
               "on" => "2026-11-30",
               "site" => "https://mishka.tools",
               "mail" => "a@b.io",
               "tone" => "calm",
               "items" => [%{"sku" => "A"}, %{"sku" => "B"}]
             }
    end

    test "a number typed whole stays a whole number, one typed with a point stays a decimal",
         %{schema: schema} do
      for {typed, read} <- [
            {"20", 20},
            {" -3 ", -3},
            {"20.5", 20.5},
            {"20.0", 20.0},
            {"2e3", 2.0e3}
          ] do
        assert {:ok, %{"ratio" => value}} =
                 Schema.cast(schema, %{"title" => "T", "ratio" => typed})

        assert value === read, "#{inspect(typed)} was read as #{inspect(value)}"
      end

      assert {:ok, %{"ratio" => 20}} = Schema.cast(schema, %{"title" => "T", "ratio" => 20})

      assert {:error, [%{field: "ratio"}]} =
               Schema.cast(schema, %{"title" => "T", "ratio" => "20 euros"})
    end

    test "reports every bad field at its path", %{schema: schema} do
      assert {:error, errors} =
               Schema.cast(schema, %{
                 "count" => "zero",
                 "site" => "ftp://x",
                 "mail" => "nope",
                 "tone" => "angry",
                 "items" => [%{"sku" => "A"}, %{}]
               })

      fields = errors |> Enum.map(& &1.field) |> Enum.sort()
      assert fields == Enum.sort(["title", "count", "site", "mail", "tone", "items.1.sku"])
    end

    test "a value of the wrong type says what its field expects, by its label", %{schema: schema} do
      assert {:error, errors} =
               Schema.cast(schema, %{
                 "title" => "x",
                 "count" => "many",
                 "ratio" => "half",
                 "live" => "maybe",
                 "on" => "soon",
                 "items" => ["sku"]
               })

      said = Map.new(errors, &{&1.field, &1.message})

      assert said == %{
               "count" => "Count must be a whole number.",
               "ratio" => "Ratio must be a number.",
               "live" => "Live must be true or false.",
               "on" => "On must be a date, such as 2026-12-01.",
               "items.0" => "Each entry of Items must be a group of fields."
             }
    end

    test "enforces bounds through guarded_struct", %{schema: schema} do
      assert {:error, [%{field: "title"}]} =
               Schema.cast(schema, %{"title" => String.duplicate("x", 11)})

      assert {:error, [%{field: "count"}]} = Schema.cast(schema, %{"title" => "x", "count" => 0})

      assert {:error, [%{field: "items"}]} =
               Schema.cast(schema, %{
                 "title" => "x",
                 "items" => [%{"sku" => "a"}, %{"sku" => "b"}, %{"sku" => "c"}]
               })
    end

    test "a number field takes negative bounds, a length does not" do
      schema =
        shape([%{"name" => "t", "type" => "float", "label" => "T", "min" => -10, "max" => 10}])

      assert {:ok, %{"t" => -2.5}} = Schema.cast(schema, %{"t" => "-2.5"})
      assert {:error, [%{field: "t", action: :min}]} = Schema.cast(schema, %{"t" => -11})

      assert {:error, _} =
               Schema.builder(%{
                 "fields" => [%{"name" => "s", "type" => "string", "label" => "S", "min" => -1}]
               })
    end

    test "says a length or a format in words, by the field's label" do
      field = %{"name" => "words", "label" => "Your answer"}

      for {rules, value, said} <- [
            {%{"type" => "text", "max" => 5}, "far too long",
             "Your answer has at most 5 characters."},
            {%{"type" => "string", "min" => 5}, "no", "Your answer has at least 5 characters."},
            {%{
               "type" => "multi_select",
               "max" => 1,
               "options" => [%{"value" => "a", "label" => "A"}, %{"value" => "b", "label" => "B"}]
             }, ["a", "b"], "Your answer takes at most 1."},
            {%{"type" => "string", "format" => "email"}, "nobody",
             "Your answer is an e-mail address, such as ana@example.com."},
            {%{"type" => "string", "format" => "slug"}, "Not a slug!",
             "Your answer has small letters, digits and dashes alone, such as my-page."},
            {%{"type" => "string", "format" => "uuid"}, "7",
             "Your answer is an id, such as 0189f7ea-4c3b-7a10-9f6e-2f1c5a7d9b20."}
          ] do
        schema = shape([Map.merge(field, rules)])

        assert {:error, [%{field: "words", message: message}]} =
                 Schema.cast(schema, %{"words" => value})

        assert String.replace(message, ["\u2068", "\u2069"], "") == said
      end
    end

    test "never makes an atom from a key it is given", %{schema: schema} do
      key = "never_an_atom_#{System.unique_integer([:positive])}"
      assert {:ok, _} = Schema.cast(schema, %{"title" => "x", key => "y"})
      assert_raise ArgumentError, fn -> String.to_existing_atom(key) end
    end

    test "builds a derives string guarded_struct accepts for every type" do
      for type <- Field.types() -- ~w(select multi_select group list) do
        {:ok, field} = Field.builder(%{"name" => "f", "type" => type, "label" => "F"})
        assert {action, _} = GuardedStruct.Validate.run(Schema.derives(field), nil)
        assert action in [:ok, :error]

        refute match?(
                 {:error, [%{action: :bad_parameters} | _]},
                 GuardedStruct.Validate.run(Schema.derives(field), nil)
               )
      end
    end
  end

  describe "a field of the format file" do
    setup do
      {:ok, shape} =
        Schema.builder(%{
          "fields" => [
            %{"name" => "note", "label" => "Note", "type" => "string"},
            %{"name" => "file", "label" => "File", "type" => "string", "format" => "file"}
          ]
        })

      %{shape: shape}
    end

    test "takes the id of a file and nothing else", %{shape: shape} do
      id = Ecto.UUID.generate()
      assert {:ok, %{"file" => ^id}} = Schema.cast(shape, %{"file" => id})
      assert {:ok, _empty} = Schema.cast(shape, %{"note" => "a"})
      assert {:error, _sentences} = Schema.cast(shape, %{"file" => "planning.mp3"})
    end

    test "takes the file picked on a form; a shape with no such field leaves it", %{shape: shape} do
      assert Schema.with_file(shape, %{"note" => "a"}, "id") == %{"note" => "a", "file" => "id"}
      assert Schema.with_file(shape, %{"note" => "a"}, nil) == %{"note" => "a"}
      assert Schema.with_file(nil, %{"note" => "a"}, "id") == %{"note" => "a"}
    end
  end

  describe "input_rows/1" do
    test "a list or a group shows its shape as JSON in a box of more lines; a plain field and no shape say value" do
      shape = %{
        "fields" => [
          %{"name" => "addresses", "type" => "list", "fields" => [%{"name" => "address"}]},
          %{"name" => "tags", "type" => "list"},
          %{"name" => "who", "type" => "group", "fields" => [%{"name" => "email"}]},
          %{"name" => "note", "type" => "string"}
        ]
      }

      assert Schema.input_rows(shape) == [
               %{
                 name: "addresses",
                 placeholder: ~s([{"address":"…"}]),
                 kind: :lines,
                 optional?: true
               },
               %{name: "tags", placeholder: ~s(["…"]), kind: :lines, optional?: true},
               %{name: "who", placeholder: ~s({"email":"…"}), kind: :lines, optional?: true},
               %{name: "note", placeholder: "value", optional?: true}
             ]

      assert Schema.input_rows(nil) == [%{name: "input", placeholder: "value", optional?: true}]
    end

    test "a long text is a box, a file is picked, and a field with help shows it" do
      shape = %{
        "fields" => [
          %{"name" => "said", "type" => "text", "help" => "Paste the transcript."},
          %{"name" => "file", "type" => "string", "format" => "file"}
        ]
      }

      assert Schema.input_rows(shape) == [
               %{
                 name: "said",
                 placeholder: "Paste the transcript.",
                 kind: :lines,
                 optional?: true
               },
               %{name: "file", placeholder: "value", kind: :file, optional?: true}
             ]
    end

    test "with no shape, the names the steps read come before the one generic row" do
      shape = %{"fields" => [%{"name" => "topic", "type" => "string"}]}

      assert Schema.input_rows(nil, ["library", "days"]) == [
               %{name: "library", placeholder: "value"},
               %{name: "days", placeholder: "value"}
             ]

      assert Schema.input_rows(shape, ["library"]) == [
               %{name: "topic", placeholder: "value", optional?: true}
             ]

      assert Schema.input_rows(nil, []) == [
               %{name: "input", placeholder: "value", optional?: true}
             ]
    end

    test "a row is called as its field is, and says whether it may stay empty" do
      shape = %{
        "fields" => [
          %{"name" => "order_id", "label" => "Order", "type" => "string", "required" => true},
          %{
            "name" => "days",
            "label" => "days",
            "type" => "integer",
            "required" => true,
            "default" => 7
          }
        ]
      }

      assert Schema.input_rows(shape) == [
               %{name: "order_id", label: "Order", placeholder: "value"},
               %{name: "days", placeholder: "7", optional?: true}
             ]
    end

    test "a name the steps read into is a box of JSON that names what they read" do
      assert Schema.input_rows(nil, ["order", "days"], %{"order" => ["id"]}) == [
               %{name: "order", placeholder: ~s({"id":"…"}), kind: :lines},
               %{name: "days", placeholder: "value"}
             ]
    end

    test "a list a For each goes through is a box of JSON that shows a list" do
      assert Schema.input_rows(nil, ["rows"], %{"rows" => []}) == [
               %{name: "rows", placeholder: ~s(["…"]), kind: :lines}
             ]

      assert Schema.read_groups(%{"rows" => ~s(["a"])}, %{"rows" => []}) ==
               {:ok, %{"rows" => ["a"]}}

      assert {:error, [%{message: message}]} =
               Schema.read_groups(%{"rows" => "a, b"}, %{"rows" => []})

      assert unmarked(message) =~ ~s(such as ["…"])
    end
  end

  describe "read_groups/2" do
    @groups %{"order" => ["id"]}

    test "reads a typed group or list as JSON and leaves the rest as it is" do
      typed = %{"order" => ~s({"id": 7, "paid": false}), "note" => ~s({"kept": 1})}

      assert Schema.read_groups(typed, @groups) ==
               {:ok, %{"order" => %{"id" => 7, "paid" => false}, "note" => ~s({"kept": 1})}}

      for given <- [%{"order" => %{"id" => 7}}, %{"order" => [1]}, %{}] do
        assert Schema.read_groups(given, @groups) == {:ok, given}
      end

      assert Schema.read_groups(%{"order" => "[1]"}, @groups) == {:ok, %{"order" => [1]}}
    end

    test "a text that is no group is refused with an example" do
      for text <- ["", "{id: 7}", "7", "null", ~s("seven")] do
        assert {:error, [%{field: "order", message: message}]} =
                 Schema.read_groups(%{"order" => text}, @groups)

        assert unmarked(message) == ~s(Write it as JSON, such as {"id":"…"}.)
      end
    end

    test "a field with a default shows the default, text as it is and the rest as JSON" do
      shape = %{
        "fields" => [
          %{"name" => "lang", "type" => "string", "default" => "en"},
          %{"name" => "count", "type" => "integer", "default" => 3},
          %{"name" => "tags", "type" => "list", "default" => ["a"]},
          %{"name" => "note", "type" => "string", "default" => nil}
        ]
      }

      assert Schema.input_rows(shape) == [
               %{name: "lang", placeholder: "en", optional?: true},
               %{name: "count", placeholder: "3", optional?: true},
               %{name: "tags", placeholder: ~s(["a"]), kind: :lines, optional?: true},
               %{name: "note", placeholder: "value", optional?: true}
             ]
    end
  end
end
