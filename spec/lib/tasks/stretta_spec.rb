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

RSpec.describe "stretta:backfill_voicings" do
  around do |example|
    Rake.with_application do
      Rake::Task.define_task(:environment)
      load Rails.root.join("lib/tasks/stretta.rake"), true
      example.run
    end
  end

  def candidate(**overrides)
    attributes = { stretta_metadata: { instrument: "Frauenchor (SA), Klavier" },
                   voicing: "SSA", voicing_status: "normalized", smd_category: "SSA Choir",
                   has_vocal: true, has_vocal_status: "normalized",
                   instruments: "Voice, Piano, Choir", instruments_status: "normalized" }
    create(:score, :stretta, **attributes.merge(overrides))
  end

  def run_task(id: nil, apply: nil, fingerprint: nil)
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with("SCORE_ID").and_return(id&.to_s)
    allow(ENV).to receive(:[]).with("APPLY").and_return(apply)
    allow(ENV).to receive(:[]).with("FINGERPRINT").and_return(fingerprint)
    task = Rake::Task["stretta:backfill_voicings"]
    task.reenable
    task.invoke
  end

  def preview(score)
    Stretta::VoicingBackfill.run(id: score.id, approval: nil).fetch(:fingerprint)
  end

  it "counts only intact old defaults with affirmative evidence and never writes by default" do
    score = candidate
    candidate(source: "smd")
    candidate(external_id: nil)
    candidate(external_id: "invalid")
    candidate(deleted_at: Time.current)
    candidate(duplicate_of: score)
    candidate(is_instrumental: true)
    candidate(has_vocal: false)
    candidate(has_vocal_status: "pending")
    candidate(voicing_status: "pending")
    candidate(instruments: "Voice, Choir")
    candidate(instruments_status: "pending")
    candidate(voicing: nil)
    candidate(voicing: "SSAA")
    candidate(voicing: "SATB", smd_category: "SATB Choir")
    candidate(smd_category: "Choir")
    candidate(voicing: "SA", smd_category: "2-Part Choir")
    [nil, {}, [], { instrument: ["Frauenchor (SA), Klavier"] }, { instrument: "" },
     { instrument: "Frauenchor, Klavier" }, { instrument: "Frauenchor (SSA), Klavier" }].each do |metadata|
      candidate(stretta_metadata: metadata)
    end
    candidate(stretta_metadata: { instrument: "Frauenchor" }, instruments: "Voice, Choir")
    expect { run_task }.to output("candidates=1\n").to_stdout
    expect(score.reload.voicing).to eq("SSA")
  end

  it "rejects malformed or ambiguous raw JSON, even when the last value matches" do
    ["{", '{"instrument":"Other","instru\\u006dent":"Frauenchor (SA), Klavier"}'].each do |raw|
      Score.where(id: candidate.id).update_all(["stretta_metadata = ?", raw])
    end
    expect { run_task }.to output("candidates=0\n").to_stdout
  end

  it "rejects incomplete or malformed approvals without opening the scope" do
    score = candidate
    fingerprint = preview(score)
    [nil, "", "0", "-1", "+1", "#{score.id},2", "#{score.id}x"].each do |id|
      expect { run_task(id: id, apply: "1", fingerprint: fingerprint) }.to raise_error(SystemExit).and output.to_stderr
    end
    [nil, "true", "0"].each do |apply|
      expect { run_task(id: score.id, apply: apply, fingerprint: fingerprint) }.to raise_error(SystemExit).and output.to_stderr
    end
    expect { run_task(id: score.id, apply: "1") }.to raise_error(SystemExit).and output.to_stderr
    expect { run_task(id: score.id, apply: "1", fingerprint: "0" * 64) }.to output("updated=0\n").to_stdout
    expect(score.reload.voicing).to eq("SSA")
  end

  it "updates only the reviewed pair and timestamp once, comparing the original JSON bytes" do
    score = candidate(group_key: "keep", is_group_representative: true, last_crawled_at: 1.day.ago)
    raw = '{ "other": 1, "instrument": "Frauenchor (SA), Klavier" }'
    Score.where(id: score.id).update_all(["stretta_metadata = ?", raw])
    before = score.reload.attributes
    neighbor = candidate
    fingerprint = preview(score)
    expect { run_task(id: score.id) }.to output("candidates=1 fingerprint=#{fingerprint}\n").to_stdout
    expect(score.reload.attributes).to eq(before)
    expect { run_task(id: neighbor.id, apply: "1", fingerprint: fingerprint) }.to output("updated=0\n").to_stdout
    travel_to(1.day.from_now) do
      expect { run_task(id: score.id, apply: "1", fingerprint: fingerprint) }.to output("updated=1\n").to_stdout
      expect(score.reload.attributes).to eq(before.merge("voicing" => "SA", "smd_category" => "2-Part Choir",
                                                        "updated_at" => Time.current))
      expect(score.stretta_metadata_before_type_cast).to eq(raw)
    end
    expect { run_task(id: score.id, apply: "1", fingerprint: fingerprint) }.to output("candidates=0\n").to_stdout
    expect(neighbor.reload.voicing).to eq("SSA")
  end

  it "accepts the unchanged SQLite timestamp written by the importer's upsert_all" do
    product = { handle: "42", title: "Example", itemtype: "Partitur", instrument: "Frauenchor (SA), Klavier",
                available_for_sale: true }
    Stretta::Importer.new.import([product])
    score = Score.find_by!(source: "stretta", external_id: product[:handle])
    score.update_columns(voicing: "SSA", smd_category: "SSA Choir")
    expect(score.reload.updated_at_before_type_cast).to match(/\.\d{3}\z/)

    fingerprint = preview(score)
    expect { run_task(id: score.id, apply: "1", fingerprint: fingerprint) }.to output("updated=1\n").to_stdout
    expect(score.reload).to have_attributes(voicing: "SA", smd_category: "2-Part Choir")
  end

  it "rejects a concurrent change to the timestamp format even for the same instant" do
    score = candidate
    reviewed = "2026-02-03 04:05:06.123"
    rewritten = "#{reviewed}000"
    scores = Score.where(id: score.id)
    scores.update_all(["updated_at = ?", reviewed])
    fingerprint = preview(score)
    allow(Stretta::VoicingBackfill).to receive(:correction).and_wrap_original do |original, row|
      original.call(row).tap { scores.update_all(["updated_at = ?", rewritten]) }
    end

    expect { run_task(id: score.id, apply: "1", fingerprint: fingerprint) }.to output("updated=0\n").to_stdout
    expect(score.reload).to have_attributes(voicing: "SSA", smd_category: "SSA Choir",
                                            updated_at_before_type_cast: rewritten)
  end

  it "invalidates approval even when another eligible scoring or whitespace replaces the evidence" do
    score = candidate
    fingerprint = preview(score)
    ["Frauenchor (SS), Klavier", "Frauenchor  (SA), Klavier"].each do |text|
      score.update_columns(stretta_metadata: { instrument: text })
      expect { run_task(id: score.id, apply: "1", fingerprint: fingerprint) }.to output("updated=0\n").to_stdout
    end
    expect(score.reload.voicing).to eq("SSA")
  end

  { stretta_metadata: { "instrument" => "Frauenchor (SS), Klavier" }, smd_category: "Choir",
    is_instrumental: false, external_id: "42" }.each do |field, value|
    it "preserves a concurrent #{field} edit between checking and writing without a timestamp change" do
      score = candidate
      fingerprint = preview(score)
      allow(Stretta::VoicingBackfill).to receive(:correction).and_wrap_original do |original, row|
        original.call(row).tap { score.update_columns(field => value) }
      end
      expect { run_task(id: score.id, apply: "1", fingerprint: fingerprint) }.to output("updated=0\n").to_stdout
      expect(score.reload).to have_attributes(:voicing => "SSA", field => value)
    end
  end
end
