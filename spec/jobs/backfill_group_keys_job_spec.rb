# frozen_string_literal: true

require "rails_helper"
require "active_record/testing/query_assertions"

RSpec.describe BackfillGroupKeysJob, type: :job do
  include ActiveSupport::Testing::Assertions
  include ActiveRecord::Assertions::QueryAssertions

  let(:thumb) { "https://img.sheetmusic.direct/catalogue/product/hl-04493257-md.jpg" }
  let(:group_key) { "birds of a feather (arr. larry moore)|hl-04493257" }

  describe "#perform" do
    it "keys parts from title + thumbnail (pass 1)" do
      part = create(:score, :smd, title: "Birds of a Feather (arr. Larry Moore) - Trombone 2", thumbnail_url: thumb)

      described_class.perform_now

      expect(part.reload.group_key).to eq(group_key)
    end

    it "keys arranger bundles once their parts are keyed (pass 2)" do
      create(:score, :smd, title: "Birds of a Feather (arr. Larry Moore) - Trombone 2", thumbnail_url: thumb)
      bundle = create(:score, :smd, title: "Birds of a Feather (arr. Larry Moore)", thumbnail_url: thumb)

      described_class.perform_now

      expect(bundle.reload.group_key).to eq(group_key)
    end

    it "marks one representative per group, preferring the Full Score (pass 4)" do
      # Loser created first with the higher price, so the spec fails if the
      # Full Score tier is dropped and price/id decide instead.
      part = create(:score, :smd, title: "Birds of a Feather (arr. Larry Moore) - Trombone 2", thumbnail_url: thumb, price_usd: 11.99)
      full = create(:score, :smd, title: "Birds of a Feather (arr. Larry Moore) - Full Score", thumbnail_url: thumb, price_usd: 7.19)

      described_class.perform_now

      expect(full.reload.is_group_representative).to be true
      expect(part.reload.is_group_representative).to be_falsey
    end

    it "leaves standalone scores unkeyed" do
      solo = create(:score, :smd, title: "Just A Solo Piece", thumbnail_url: thumb)

      described_class.perform_now

      expect(solo.reload.group_key).to be_nil
      expect(solo.is_group_representative).to be_falsey
    end

    it "clears a stale key when a title no longer groups (self-healing)" do
      orphan = create(:score, :smd, title: "Renamed Standalone", thumbnail_url: thumb, group_key: "old|hl-04493257")

      described_class.perform_now

      expect(orphan.reload.group_key).to be_nil
    end

    it "moves bundles and parents directly to the new edition and writes no keys on a stable rerun" do
      listings = ["Birds of a Feather", "Birds of a Feather (arr. Larry Moore)"].map do |title|
        create(:score, :smd, title: "#{title} - Full Score", thumbnail_url: thumb, smd_category: "Concert Band")
        create(:score, :smd, title: title, thumbnail_url: thumb, smd_category: "Concert Band", group_key: "#{title.downcase}|hl-123")
      end

      key_update = /UPDATE "?scores"? SET "?group_key"?/i
      assert_queries_match(key_update, count: 4) do
        expect(described_class.perform_now).to eq(part_keys: 2, bundle_keys: 1, parent_keys: 1, representatives: 2)
      end
      expect(listings.map { |score| score.reload.group_key }).to eq(["birds of a feather|hl-04493257", group_key])
      assert_no_queries_match(key_update) do
        expect(described_class.perform_now).to eq(part_keys: 0, bundle_keys: 0, parent_keys: 0, representatives: 0)
      end
    end

    it "prefers the Conductor score when no Full Score exists" do
      part = create(:score, :smd, title: "Birds of a Feather (arr. Larry Moore) - Aux Percussion", thumbnail_url: thumb, price_usd: 11.99)
      conductor = create(:score, :smd, title: "Birds of a Feather (arr. Larry Moore) - Conductor Score", thumbnail_url: thumb, price_usd: 7.19)

      described_class.perform_now

      expect(conductor.reload.is_group_representative).to be true
      expect(part.reload.is_group_representative).to be_falsey
    end

    it "prefers the pricier row among same-tier parts" do
      # Cheaper row created first so id order diverges from price order —
      # otherwise this passes even if the price tiebreak is dropped.
      cheap = create(:score, :smd, title: "Birds of a Feather (arr. Larry Moore) - Aux Percussion", thumbnail_url: thumb, price_usd: 5.39)
      pricey = create(:score, :smd, title: "Birds of a Feather (arr. Larry Moore) - Trombone 2", thumbnail_url: thumb, price_usd: 11.99)

      described_class.perform_now

      expect(pricey.reload.is_group_representative).to be true
      expect(cheap.reload.is_group_representative).to be_falsey
    end

    it "breaks equal-price ties by id, deterministically" do
      first = create(:score, :smd, title: "Birds of a Feather (arr. Larry Moore) - Trombone 2", thumbnail_url: thumb, price_usd: 7.19)
      second = create(:score, :smd, title: "Birds of a Feather (arr. Larry Moore) - Aux Percussion", thumbnail_url: thumb, price_usd: 7.19)

      described_class.perform_now

      expect(first.reload.is_group_representative).to be true
      expect(second.reload.is_group_representative).to be_falsey
    end

    it "never makes a soft-deleted row the representative" do
      deleted_full = create(:score, :smd, title: "Birds of a Feather (arr. Larry Moore) - Full Score", thumbnail_url: thumb, deleted_at: Time.current)
      active_part = create(:score, :smd, title: "Birds of a Feather (arr. Larry Moore) - Trombone 2", thumbnail_url: thumb)

      described_class.perform_now

      expect(active_part.reload.is_group_representative).to be true
      expect(deleted_full.reload.is_group_representative).to be_falsey
    end

    it "clears a stale representative flag on a row that no longer qualifies" do
      stale = create(:score, :smd, title: "Ungrouped Solo Piece", thumbnail_url: thumb, is_group_representative: true)

      described_class.perform_now

      expect(stale.reload.is_group_representative).to be_falsey
    end

    it "returns exact per-pass counts" do
      create(:score, :smd, title: "Birds of a Feather (arr. Larry Moore) - Full Score", thumbnail_url: thumb)

      stats = described_class.perform_now

      expect(stats).to eq(part_keys: 1, bundle_keys: 0, parent_keys: 0, representatives: 1)
    end
  end

  describe "#assign_stretta_representatives" do
    it "limits both candidates and flag changes to Stretta even if keys collide" do
      smd = create(:score, :smd, group_key: "shared", group_rank: 1, is_group_representative: true)
      stretta = create(:score, :stretta, group_key: "shared", group_rank: 70)
      stale = create(:score, :stretta, group_key: "old", deleted_at: Time.current, is_group_representative: true)

      expect(described_class.new.assign_stretta_representatives).to eq(2)
      expect(smd.reload.is_group_representative).to be(true)
      expect(stretta.reload.is_group_representative).to be(true)
      expect(stale.reload.is_group_representative).to be_nil
      expect(described_class.new.assign_stretta_representatives).to eq(0)
    end
  end

  describe "arranger bundles (pass 2)" do
    let(:title) { "Starlit Path (arr. Sol Vale)" }
    let(:key) { Score.derive_group_key("#{title} - Flute", thumb) }

    def listing(category, suffix: nil, **attrs)
      create(:score, :smd, title: [ title, suffix ].compact.join(" - "), thumbnail_url: thumb,
                           smd_category: category, **attrs)
    end

    def grouping_state
      Score.order(:id).pluck(:group_key, :is_group_representative, :duplicate_of_id)
    end

    it "separates a choral score from an instrumental pack without splitting off its parts" do
      choir = listing("SATB Choir", group_key: key)
      pack = listing("Choir Instrumental Pak", group_key: key, is_group_representative: true, price_usd: 39)
      flute = listing("Choir Instrumental Pak", suffix: "Flute")
      cello = listing("Choir Instrumental Pak", suffix: "Cello")

      described_class.perform_now

      expect(choir.reload.group_key).to be_nil
      expect(choir.canonical_score).to be_nil
      expect(pack.reload.group_key).to eq(key)
      expect(pack.grouped_parts).to contain_exactly(flute, cello)
      expect(flute.reload.canonical_score).to eq(pack)
      expect(Score.active.search("Starlit Path")).to contain_exactly(choir, pack)
      expect(Score.active.search("Starlit Flute")).to contain_exactly(pack)
      expect(Score.active.deduplicate_arrangements).to contain_exactly(choir, pack)
      expect(Score.active.smd_group_representatives).to contain_exactly(pack)
    end

    it "replaces a stale choral representative even with a deleted vocal part, and converges" do
      choir = listing("SAB Choir", group_key: key, is_group_representative: true)
      listing("SAB Choir", suffix: "Soprano", deleted_at: Time.current)
      full = listing("Choir Instrumental Pak", suffix: "Full Score")
      part = listing("Choir Instrumental Pak", suffix: "Trumpet")

      described_class.perform_now

      expect(choir.reload.group_key).to be_nil
      expect(Score.active.smd_group_representatives).to contain_exactly(full)
      expect(part.reload.canonical_score).to eq(full)
      expect { described_class.perform_now }.not_to change { grouping_state }
    end

    it "promotes the trumpet rather than a suppressed Full Score after detaching the choir" do
      winner = create(:score, :stretta)
      choir = listing("SATB Choir", group_key: key, is_group_representative: true)
      full = listing("Choir Instrumental Pak", suffix: "Full Score", duplicate_of: winner)
      trumpet = listing("Choir Instrumental Pak", suffix: "Trumpet", is_group_representative: false)

      described_class.perform_now

      expect(choir.reload.group_key).to be_nil
      expect(full.reload.canonical_score).to eq(winner)
      expect(Score.active.smd_group_representatives).to contain_exactly(trumpet)
      expect(Score.active.search("Starlit Path")).to contain_exactly(choir, trumpet)
      expect(Score.active.where(source: "smd").deduplicate_arrangements).to contain_exactly(choir, trumpet)
      expect { described_class.perform_now }.not_to change { grouping_state }
    end

    it "clears the stale representative when only suppressed or deleted pack members remain" do
      choir = listing("SATB Choir")
      full = listing("Choir Instrumental Pak", suffix: "Full Score", duplicate_of: create(:score, :stretta),
                     group_key: key, is_group_representative: true)
      listing("Choir Instrumental Pak", suffix: "Trumpet", deleted_at: Time.current)

      described_class.perform_now

      expect(choir.reload.group_key).to be_nil
      expect(full.reload.group_key).to eq(key)
      expect(Score.smd_group_representatives).to be_empty
      expect(Score.active.search("Starlit Path")).to contain_exactly(choir)
      expect(Score.active.where(source: "smd").deduplicate_arrangements).to contain_exactly(choir)
      expect { described_class.perform_now }.not_to change { grouping_state }
    end

    it "leaves winner eligibility unchanged for another SMD edition and Stretta in the same run" do
      winner = create(:score)
      choir = listing("SATB Choir")
      listing("Choir Instrumental Pak", suffix: "Trumpet")
      other_thumb = thumb.sub("04493257", "04493258")
      listing("SATB Choir", thumbnail_url: other_thumb, deleted_at: Time.current)
      full = listing("Choir Instrumental Pak", suffix: "Full Score", thumbnail_url: other_thumb, duplicate_of: winner)
      listing("Choir Instrumental Pak", suffix: "Trumpet", thumbnail_url: other_thumb)
      stretta = create(:score, :stretta, group_key: "stretta:ordinary", group_rank: 10, duplicate_of: winner)
      create(:score, :stretta, group_key: "stretta:ordinary", group_rank: 70)

      described_class.perform_now

      expect(choir.reload.group_key).to be_nil
      expect(full.reload.is_group_representative).to be(true)
      expect(stretta.reload.is_group_representative).to be(true)
    end

    it "counts a deleted part for bundle existence but never lets old bundle keys sustain each other" do
      bundle = listing("Concert Band")
      deleted = listing("Concert Band", deleted_at: Time.current)
      part = listing("Concert Band", suffix: "Flute", deleted_at: Time.current)
      described_class.perform_now
      expect([bundle.reload.group_key, deleted.reload.group_key]).to eq([key, key])

      part.update!(title: "No longer a part")
      described_class.perform_now

      expect([bundle, deleted, part].map { |score| score.reload.group_key }).to all(be_nil)
      expect(bundle.is_group_representative).to be_nil
    end

    it "keeps multiple voicings separate even if an uncategorized bundle was keyed first" do
      set = listing(nil)
      satb = listing("SATB Choir")
      ttb = listing("TTB Choir")
      part = listing("Choir Instrumental Pak", suffix: "Trombone")

      described_class.perform_now

      expect(set.reload.grouped_parts).to contain_exactly(part)
      expect(satb.reload.group_key).to be_nil
      expect(ttb.reload.group_key).to be_nil
    end

    it "preserves a choral set with real vocal and instrumental parts" do
      set = listing("SATB Choir")
      voice = listing("SATB Choir", suffix: "Tenor")
      flute = listing("Choir Instrumental Pak", suffix: "Flute")

      described_class.perform_now

      expect(set.reload.grouped_parts).to contain_exactly(voice, flute)
    end

    it "keeps a set when even one active part lacks a category" do
      pack_part = listing("Choir Instrumental Pak", suffix: "Flute")
      unlabelled = listing(nil, suffix: "Piano")
      set = listing("Choir")

      described_class.perform_now

      expect(set.reload.grouped_parts).to contain_exactly(pack_part, unlabelled)
    end

    it "does not infer a conflict from a deleted pack part and an unlabelled active part" do
      set = listing("Choir")
      listing("Choir Instrumental Pak", suffix: "Flute", deleted_at: Time.current)
      part = listing(nil, suffix: "Piano")

      described_class.perform_now

      expect(set.reload.grouped_parts).to contain_exactly(part)
    end

    it "preserves duplicate and match suppressions when detaching a choral listing" do
      winner = create(:score, :stretta)
      choir = listing("SSA Choir", group_key: key, duplicate_of: winner)
      link = ScoreSmdMatch.create!(score: create(:score), smd_score: choir, rank: 1, suppressed: true)
      listing("Choir Instrumental Pak", suffix: "Violin")

      described_class.perform_now

      expect(choir.reload.group_key).to be_nil
      expect(choir.canonical_score).to eq(winner)
      expect(Score.active.search("Starlit Path")).not_to include(choir)
      expect(Score.active.deduplicate_arrangements).not_to include(choir)
      expect(link.reload).to be_suppressed
    end
  end

  describe "complete-set listings (pass 3)" do
    let(:set_group_key) { "birds of a feather|hl-04493257" }

    it "absorbs the set listing and makes it the representative" do
      # Set priced BELOW the Full Score, so only the bare-title tier can win —
      # the spec fails if that tier is dropped from the ranking.
      full = create(:score, :smd, title: "Birds of a Feather - Full Score", thumbnail_url: thumb, smd_category: "Concert Band", price_usd: 52.99)
      set = create(:score, :smd, title: "Birds of a Feather", thumbnail_url: thumb, smd_category: "Concert Band", price_usd: 9.99)

      described_class.perform_now

      expect(set.reload.group_key).to eq(set_group_key)
      expect(set.is_group_representative).to be true
      expect(full.reload.is_group_representative).to be_falsey
    end

    it "does not take a category match from stale listings when the part changes category" do
      part = create(:score, :smd, title: "Birds of a Feather - Full Score", thumbnail_url: thumb, smd_category: "SATB Choir")
      vocal = create(:score, :smd, title: "Birds of a Feather", thumbnail_url: thumb, smd_category: "SATB Choir")
      described_class.perform_now
      expect(vocal.reload.group_key).to eq(set_group_key)

      part.update!(smd_category: "Choir Instrumental Pak")
      create(:score, :smd, title: "Renamed", thumbnail_url: thumb, smd_category: "SATB Choir", group_key: set_group_key)
      described_class.perform_now

      expect(vocal.reload.group_key).to be_nil
      expect(part.reload.is_group_representative).to be(true)
    end

    it "never absorbs audio products" do
      create(:score, :smd, title: "Birds of a Feather - Full Score", thumbnail_url: thumb, smd_category: "SATB Choir Audio - Full Performance")
      audio = create(:score, :smd, title: "Birds of a Feather", thumbnail_url: thumb, smd_category: "SATB Choir Audio - Full Performance")

      described_class.perform_now

      expect(audio.reload.group_key).to be_nil
    end

    it "leaves all bare listings visible when several share the group's code" do
      create(:score, :smd, title: "Birds of a Feather - Full Score", thumbnail_url: thumb, smd_category: "Concert Band")
      set = create(:score, :smd, title: "Birds of a Feather", thumbnail_url: thumb, smd_category: "Concert Band")
      described_class.perform_now
      expect(set.reload.group_key).to eq(set_group_key)

      other = create(:score, :smd, title: set.title, thumbnail_url: thumb, smd_category: nil)
      described_class.perform_now

      expect(set.reload.group_key).to be_nil
      expect(other.reload.group_key).to be_nil
    end

    it "excludes the set listing and soft-deleted rows from the PARTS badge" do
      full = create(:score, :smd, title: "Birds of a Feather - Full Score", thumbnail_url: thumb, smd_category: "Concert Band")
      part = create(:score, :smd, title: "Birds of a Feather - Trombone 2", thumbnail_url: thumb, smd_category: "Concert Band")
      create(:score, :smd, title: "Birds of a Feather - Viola", thumbnail_url: thumb, smd_category: "Concert Band", deleted_at: Time.current)
      set = create(:score, :smd, title: "Birds of a Feather", thumbnail_url: thumb, smd_category: "Concert Band")

      described_class.perform_now

      expect(set.reload.group_parts_count).to eq(2)
      expect(set.grouped_parts).to contain_exactly(full, part)
    end

    it "surfaces the same card in search and browse dedup" do
      full = create(:score, :smd, title: "Birds of a Feather - Full Score", thumbnail_url: thumb, smd_category: "Concert Band")
      part = create(:score, :smd, title: "Birds of a Feather - Trombone 2", thumbnail_url: thumb, smd_category: "Concert Band")
      set = create(:score, :smd, title: "Birds of a Feather", thumbnail_url: thumb, smd_category: "Concert Band", price_usd: 52.99)

      described_class.perform_now

      search_ids = Score.search("birds feather").pluck(:id)
      expect(search_ids).to include(set.id)
      expect(search_ids).not_to include(full.id, part.id)
      expect(Score.deduplicate_arrangements.where(group_key: set.reload.group_key)).to contain_exactly(set)
    end
  end
end
