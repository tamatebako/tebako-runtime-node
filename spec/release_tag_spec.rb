# frozen_string_literal: true

require "spec_helper"

$LOAD_PATH.unshift(File.expand_path("../tools/lib", __dir__))
require "release_tag"

RSpec.describe ReleaseTag do
  RELEASE_TAG_RECIPE = {
    "runtime" => { "wrapper_tebako" => "2.8.103" },
    "flavors" => {
      "official" => { "implementation" => "node", "language_version" => "24",
                      "upstream" => { "version" => "24.24.0" } }
    }
  }.freeze

  it "accepts v<line> and v<line>-<N> (N >= 2)" do
    expect(described_class.parse("v2.8.103").line).to eq("2.8.103")
    expect(described_class.parse("v2.8.103").serial).to be_nil
    expect(described_class.parse("v2.8.103-2").line).to eq("2.8.103")
    expect(described_class.parse("v2.8.103-2").serial).to eq(2)
    expect(described_class.parse("v2.8.103-17").serial).to eq(17)
  end

  it "refuses every other shape by name" do
    %w[v2.8.103-1 v2.8.103-0 v2.8.103-a v0.17.0-rc1 v2.8.103-2-1 v2 v2.8.103-rc.1
       2.8.103 v2.8.103-].each do |tag|
      expect { described_class.parse(tag) }.to raise_error(ReleaseTag::TagError, /#{Regexp.escape(tag)}/)
    end
  end

  it "ignores the serial for the flavor mapping and maps the line" do
    _parsed, names = described_class.guard(RELEASE_TAG_RECIPE, "v2.8.103-2")
    expect(names).to eq(["official"])
    expect(described_class.line("v2.8.103-2")).to eq("2.8.103")
  end

  it "refuses a line matching no flavor" do
    expect { described_class.guard(RELEASE_TAG_RECIPE, "v2.8.104") }
      .to raise_error(ReleaseTag::MappingError, /matches no flavor/)
  end

  it "mints the first release as v<line> and later ones as -max+1, never -1" do
    expect(described_class.next_tag("2.8.103", [])).to eq("v2.8.103")
    expect(described_class.next_tag("2.8.103", ["v2.8.103"])).to eq("v2.8.103-2")
    expect(described_class.next_tag("2.8.103", %w[v2.8.103 v2.8.103-2])).to eq("v2.8.103-3")
  end

  it "maps both LTS-line flavors of the one official distribution on the shared line" do
    two_line = Marshal.load(Marshal.dump(RELEASE_TAG_RECIPE))
    two_line["flavors"]["official26"] = {
      "implementation" => "node", "language_version" => "26",
      "upstream" => { "version" => "26.15.1" }
    }
    _parsed, names = described_class.guard(two_line, "v2.8.103-2")
    expect(names).to contain_exactly("official", "official26")
  end

  it "refuses two flavors with the same implementation and language line" do
    collided = Marshal.load(Marshal.dump(RELEASE_TAG_RECIPE))
    collided["flavors"]["official_dup"] = {
      "implementation" => "node", "language_version" => "24",
      "upstream" => { "version" => "24.24.0" }
    }
    expect { described_class.guard(collided, "v2.8.103-2") }
      .to raise_error(ReleaseTag::MappingError, /BOTH flavors/)
  end

  it "mints only on a recipe version move, not on a tools-pin roll" do
    old_recipe = Marshal.load(Marshal.dump(RELEASE_TAG_RECIPE))
    tools_only = Marshal.load(Marshal.dump(RELEASE_TAG_RECIPE))
    tools_only["runtime"]["wrapper_tebako"] = "2.9.0"
    expect(described_class.changed_flavors(old_recipe, tools_only)).to be_empty
    expect(described_class.mint_plan(old_recipe, tools_only, ["v2.8.103"])).to be_empty

    bumped = Marshal.load(Marshal.dump(RELEASE_TAG_RECIPE))
    bumped["flavors"]["official"]["upstream"]["version"] = "24.24.1"
    plan = described_class.mint_plan(old_recipe, bumped, ["v2.8.103"])
    expect(plan.map(&:tag)).to eq(["v2.8.103-2"])
  end
end
