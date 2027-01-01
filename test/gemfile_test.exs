defmodule RuBEAM.GemfileTest do
  use ExUnit.Case, async: false
  alias RuBEAM.Gemfile

  @lock """
  GIT
    remote: https://example.com/shop/engines.git
    revision: 0123456789abcdef0123456789abcdef01234567
    branch: main
    specs:
      billing (0.3.0)
        text (>= 1.0)

  PATH
    remote: vendor/ours
    specs:
      ours (0.1.0)

  GEM
    remote: https://rubygems.org/
    specs:
      nokogiri (1.19.6-arm64-darwin)
        racc (~> 1.4)
      nokogiri (1.19.6-x86_64-linux-gnu)
      absent (2.0.0)
      text (1.2.0)

  PLATFORMS
    arm64-darwin

  DEPENDENCIES
    billing!
    text (~> 1.2)

  BUNDLED WITH
     4.0.13
  """

  setup do
    root = Path.join(System.tmp_dir!(), "rubeam_gemfile_#{System.unique_integer([:positive])}")
    write = fn path, text -> path = Path.join(root, path); File.mkdir_p!(Path.dirname(path)); File.write!(path, text) end
    write.("app/Gemfile.lock", @lock)
    write.("app/vendor/ours/ours.gemspec", "")
    write.("app/vendor/ours/lib/ours.rb", "OURS = 1")
    write.("gems/gems/text-1.2.0/lib/text.rb", "TEXT = \"1.2.0\"")
    write.("gems/gems/text-1.3.1/lib/text.rb", "TEXT = \"1.3.1\"")
    write.("gems/gems/other-1.0.0/lib/other.rb", "OTHER = 1")
    write.("gems/gems/nokogiri-1.19.6-arm64-darwin/lib/nokogiri.rb", "")
    write.("gems/bundler/gems/engines-0123456789ab/billing/billing.gemspec", "")
    write.("gems/bundler/gems/engines-0123456789ab/billing/lib/billing.rb", "BILLING = 1")
    before = System.get_env("BUNDLE_GEMFILE")
    System.put_env("BUNDLE_GEMFILE", Path.join(root, "app/Gemfile"))
    on_exit(fn ->
      if before, do: System.put_env("BUNDLE_GEMFILE", before), else: System.delete_env("BUNDLE_GEMFILE")
      File.rm_rf!(root)
    end)
    {:ok, root: root, gems: Path.join(root, "gems")}
  end

  test "a lock's gems, not their dependencies" do
    assert [{"billing", "0.3.0", {:git, _, _}}, {"ours", "0.1.0", {:path, "vendor/ours"}}, {"nokogiri", "1.19.6", :gem}, {"absent", "2.0.0", :gem}, {"text", "1.2.0", :gem}] =
             Gemfile.parse(@lock)
  end

  test "a gem's version by its module, and versions in order" do
    assert Gemfile.version("Text") == "1.2.0"
    assert Gemfile.version("Nowhere") == nil
    for {a, b, r} <- [{"2.0", "2.0.0", :eq}, {"2.16.0", "2.9", :gt}, {"2.0.rc1", "2.0", :lt}, {"2.0.0.pre1", "2.0.0.pre2", :lt}, {"1.10", "2", :lt}],
        do: assert Gemfile.compare(a, b) == r
  end

  test "Rails' own Action Cable comes before its backport", %{root: root, gems: gems} do
    File.write!(Path.join(root, "app/Gemfile.lock"), """
    GEM
      remote: https://rubygems.org/
      specs:
        actioncable (8.2.0)
        actioncable-next (0.3.4)
          text
        text (1.2.0)
    """)

    assert Enum.map(Gemfile.libs([gems]), &elem(&1, 0)) == ~w(text actioncable actioncable-next)
  end

  test "a gem comes before those it depends on, as in Bundler's load path", %{gems: gems} do
    assert Enum.map(Gemfile.libs([gems]), &elem(&1, 0)) == ~w(ours nokogiri billing text absent)
  end

  test "what Bundler.require requires", %{root: root} do
    gemfile = Path.join(root, "app/Gemfile")

    File.write!(gemfile, """
    source "https://rubygems.org"
    git_source(:github) { |repo| "https://github.com/\#{repo}.git" }
    override "i18n", with: "text", in: "billing"
    gem "text", "~> 1.2"
    gem "billing", github: "shop/engines", require: "billing/all"
    gem "quiet", require: false
    gem "two", require: ["two/a", "two/b"]
    gem "console", group: :development
    group :development, :test do
      gem "tools"
    end
    """)

    base = [{"text", :default}, {"billing", ["billing/all"]}, {"two", ["two/a", "two/b"]}]
    assert Gemfile.requires(["default", "production"]) == base
    assert Gemfile.requires(["default", "development"]) == base ++ [{"console", :default}, {"tools", :default}]
    assert Gemfile.requires(["test"]) == [{"tools", :default}]

    File.write!(gemfile, "gem \"text\"\neval_gemfile \"more.rb\"\n")
    assert_raise RuBEAM.Loader.Error, ~r/Gemfile:2: the Gemfile is read, not run/, fn -> Gemfile.requires(["default"]) end
    File.write!(gemfile, "gem \"text\", require: ENV[\"X\"]\n")
    assert_raise RuBEAM.Loader.Error, ~r/`require:` of the gem text isn't a literal/, fn -> Gemfile.requires(["default"]) end
  end

  test "each gem's lib, the locked version's", %{root: root, gems: gems} do
    libs = Map.new(Gemfile.libs([gems]), fn {n, _, lib} -> {n, lib && Path.relative_to(lib, root)} end)

    assert libs == %{
             "billing" => "gems/bundler/gems/engines-0123456789ab/billing/lib",
             "ours" => "app/vendor/ours/lib",
             "nokogiri" => "gems/gems/nokogiri-1.19.6-arm64-darwin/lib",
             "absent" => nil,
             "text" => "gems/gems/text-1.2.0/lib"
           }
  end

  test "says why a gem isn't there", %{gems: gems} do
    assert Gemfile.why("absent.rb", nil, [gems]) =~ "absent 2.0.0, which isn't installed: run `bundle install`"
    assert Gemfile.why("other.rb", Path.join(gems, "gems/other-1.0.0/lib/other.rb"), [gems]) =~ "It's in the gem other, which"
    assert Gemfile.why("nowhere.rb", nil, [gems]) == ""
  end

  test "gems installed with the application", %{root: root} do
    File.mkdir_p!(Path.join(root, "app/.bundle"))
    File.write!(Path.join(root, "app/.bundle/config"), "---\nBUNDLE_PATH: \"vendor/bundle\"\n")
    lib = Path.join(root, "app/vendor/bundle/ruby/4.0.0/gems/text-1.2.0/lib")
    File.mkdir_p!(lib)
    assert {"text", "1.2.0", ^lib} = List.keyfind(Gemfile.libs([]), "text", 0)
    assert Gemfile.directory_of("text") == Path.dirname(lib)
    assert Gemfile.directory_of("absent") == nil
    # one of assets alone
    File.mkdir_p!(Path.join(root, "app/vendor/bundle/ruby/4.0.0/gems/absent-2.0.0/app"))
    assert Gemfile.directory_of("absent") == Path.join(root, "app/vendor/bundle/ruby/4.0.0/gems/absent-2.0.0")
  end

  test "no lock" do
    System.put_env("BUNDLE_GEMFILE", "/nowhere/Gemfile")
    assert Gemfile.lock_path() == nil
    assert Gemfile.libs([]) == nil
    assert Gemfile.why("x.rb", nil, []) == ""
  end
end
