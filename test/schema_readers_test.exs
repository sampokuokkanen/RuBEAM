defmodule Corundum.SchemaReadersTest do
  use ExUnit.Case, async: true
  alias Corundum.SchemaReaders, as: R

  # (the answers are ActiveSupport's, from CRuby)
  test "pluralizes as ActiveSupport's default inflections" do
    words = ~w(post category address person salesperson child box quiz status mouse octopus analysis
               information post_information wolf knife hive matrix ox bus tomato datum)

    plurals = ~w(posts categories addresses people salespeople children boxes quizzes statuses mice octopi
                 analyses information post_informations wolves knives hives matrices oxen buses tomatoes data)

    assert Enum.map(words, &R.pluralize/1) == plurals
    assert Enum.map(~w(BlogPost HTMLParser APIKey2), &R.underscore/1) == ~w(blog_post html_parser api_key2)
  end

  test "reads each table's columns from a dump" do
    path = Path.join(__DIR__, "rails/ar_schema_readers.schema_cache.yml")
    t = R.tables(path)
    assert t["posts"] == ~w(id title votes published_at body)
    assert t["legacy_items"] == ~w(id label)
  end

  @tag :tmp_dir
  test "reads each table's columns from a schema.rb", %{tmp_dir: dir} do
    path = Path.join(dir, "schema.rb")

    File.write!(path, """
    ActiveRecord::Schema[8.2].define(version: 2026_12_05_120000) do
      create_table "posts", force: :cascade do |t|
        t.string "title", default: "x", null: false
        t.column "kind", "enum"
        t.index ["title"], name: "index_posts_on_title"
        t.index "lower(title)", name: "by_lower_title"
        t.check_constraint "votes >= 0", name: "positive"
      end
      create_table "only", id: false, force: :cascade do |t|
        t.bigint "post_id"
      end
      add_foreign_key "only", "posts"
    end
    """)

    assert R.tables(path) == %{"posts" => ~w(title kind), "only" => ~w(post_id)}
  end

  test "readers for models whose table follows from the source" do
    src = """
    class ApplicationRecord < ActiveRecord::Base
      self.abstract_class = true
    end
    class Post < ApplicationRecord
      def votes = super * 2
    end
    class Dog < Post; end
    class Item < ApplicationRecord
      self.table_name = "legacy_items"
    end
    class Odd < ApplicationRecord
      self.table_name_prefix = "x_"
    end
    """

    stmts = src |> Corundum.Parser.parse_string!("t.rb") |> Map.get("statements") |> Map.get("body") |> Corundum.Compiler.Namespaces.flatten()
    classes = for %{"type" => "class_node", "name" => n} = c <- stmts, into: %{}, do: {n, %{module?: false, sup: c["superclass"] && Corundum.Compiler.Namespaces.path_name(c["superclass"])}}
    classes = Map.put(classes, "ActiveRecord::Base", %{module?: false, sup: nil})
    tables = %{"posts" => ~w(id title votes), "legacy_items" => ~w(id label), "odds" => ~w(id)}
    defined? = fn c, n -> if c == "Post" and n == "votes", do: :own, else: n == "id" end

    out = R.source(classes, stmts, tables, defined?)
    assert out =~ "module Post::CorundumColumnReaders\n  def votes"
    assert out =~ ~s(class Post\n  include Post::CorundumColumnReaders\n  def self.__corundum_columns = ["title", "votes"]\n  def title)
    assert out =~ ~s(class Item\n  def self.__corundum_columns = ["label"])
    # (an STI subclass has its superclass's; a table with a prefix isn't guessed)
    refute out =~ "class Dog"
    refute out =~ "class Odd"
    refute out =~ "class ApplicationRecord"
  end
end
