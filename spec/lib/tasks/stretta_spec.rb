# frozen_string_literal: true

require "rails_helper"
require "rake"
require "tempfile"
require "zlib"

RSpec.describe "stretta:import" do
  let(:title) { "Starlit Path (arr. Sol Vale)" }

  def suppressed_pack(code, winner)
    thumb = "https://example.test/hl-#{code}-md.jpg"
    create(:score, :smd, title: title, thumbnail_url: thumb, smd_category: "SATB Choir")
    create(:score, :smd, title: "#{title} - Full Score", thumbnail_url: thumb,
                         smd_category: "Choir Instrumental Pak", duplicate_of: winner)
  end

  def regroup(product)
    client = instance_double(Stretta::Client)
    allow(Stretta::Client).to receive(:new).and_return(client)
    expect(client).to receive(:products).with([product[:handle]], verify_metadata: true).and_return([product])

    Tempfile.create do |list|
      Zlib::GzipWriter.open(list.path) { |gz| gz.puts product[:handle] }
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with("LIST").and_return(list.path)
      allow(ENV).to receive(:[]).with("REGROUP").and_return("1")
      Rake.with_application do
        Rake::Task.define_task(:environment)
        load Rails.root.join("lib/tasks/stretta.rake")
        Rake::Task["stretta:import"].invoke
      end
    end
  end

  it "regroups only Stretta after separating SMD choirs, with and without an eligible pack representative" do
    product = { handle: "42", title: "New Suite", itemtype: "Partitur", available_for_sale: true }
    score = create(:score, :stretta, external_id: product[:handle])
    part = create(:score, :stretta, group_key: Stretta::Grouping.key(product), group_rank: 70)
    full = suppressed_pack(101, score)
    trumpet = create(:score, :smd, title: "#{title} - Trumpet", thumbnail_url: full.thumbnail_url,
                                   smd_category: "Choir Instrumental Pak")
    suppressed_pack(102, score)

    BackfillGroupKeysJob.new.perform
    expect(Score.smd_group_representatives).to contain_exactly(trumpet)
    expect(part.reload.is_group_representative).to be(true)

    expect { regroup(product) }.to output(/representatives: 1/).to_stdout

    expect(score.reload.group_key).to eq(part.group_key)
    expect(score.is_group_representative).to be(true)
    expect(part.reload.is_group_representative).to be_nil
    expect(Score.smd_group_representatives).to contain_exactly(trumpet)
  end
end
