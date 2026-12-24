# frozen_string_literal: true

require "rails_helper"

RSpec.describe PartnerEditions do
  let(:free) { create(:score, title: "Casta Diva", composer: "Bellini", instruments: "Voice, Piano") }

  def contest(smd_instrument, stretta_instruments)
    smd = create(:score, :smd, title: "Casta Diva", main_instrument: smd_instrument)
    stretta = create(:score, :stretta, title: "Casta Diva", instruments: stretta_instruments)
    ScoreSmdMatch.create!(score: free, smd_score: smd, rank: 1)
    ScoreStrettaMatch.create!(score: free, stretta_score: stretta, rank: 1)
    [ smd, stretta ]
  end

  it "shows the edition that fits the free score, not the incumbent" do
    smd, stretta = contest("Piano", "Voice, Piano")

    result = described_class.for(free.reload)

    expect(result.stretta).to eq([ stretta ])
    expect(result.smd).not_to include(smd)
  end

  it "keeps SMD in English when neither edition fits" do
    smd, stretta = contest("Piano", "Trumpet")

    result = I18n.with_locale(:en) { described_class.for(free.reload) }

    expect(result.smd).to eq([ smd ])
    expect(result.stretta).not_to include(stretta)
  end

  # Both are real products from real shops; at equal fit the reader's locale is the
  # only thing left that distinguishes them.
  describe "when both fit equally" do
    it "shows the German shop on the German locale" do
      _smd, stretta = contest("Choir", "Voice, Piano")
      other = create(:score, :stretta, title: "Casta Diva", instruments: "Voice, Piano")
      ScoreStrettaMatch.create!(score: free, stretta_score: other, rank: 2)

      result = I18n.with_locale(:de) { described_class.for(free.reload) }

      expect(result.stretta).to eq([ stretta, other ])
      expect(result.smd).to be_empty
    end

    it "keeps SMD elsewhere" do
      smd = create(:score, :smd, title: "Casta Diva", main_instrument: "Choir")
      stretta = create(:score, :stretta, title: "Casta Diva", instruments: "Voice")
      ScoreSmdMatch.create!(score: free, smd_score: smd, rank: 1)
      ScoreStrettaMatch.create!(score: free, stretta_score: stretta, rank: 1)

      result = I18n.with_locale(:en) { described_class.for(free.reload) }

      expect(result.smd).to eq([ smd ])
      expect(result.stretta).to be_empty
    end
  end

  describe "when several editions share a normalized title" do
    let(:choir) { create(:score, :smd, title: free.title, main_instrument: "Choir") }
    let(:pack) { create(:score, :smd, title: "CASTA DIVA", main_instrument: "Trumpet") }
    let(:voice) { create(:score, :stretta, title: "Casta-Diva", instruments: "Voice") }
    let(:piano) { create(:score, :stretta, title: free.title, instruments: "Piano") }

    def rank_editions(smd:, stretta:)
      smd.each.with_index(1) { |edition, rank| ScoreSmdMatch.create!(score: free, smd_score: edition, rank: rank) }
      stretta.each.with_index(1) { |edition, rank| ScoreStrettaMatch.create!(score: free, stretta_score: edition, rank: rank) }
    end

    it "breaks a tie between the best fits by locale, preserving other titles and rank order" do
      overture = create(:score, :smd, title: "Norma Overture")
      aria = create(:score, :stretta, title: "Ah! non credea mirarti")
      smd = [ choir, overture, pack ]
      stretta = [ piano, aria, voice ]
      rank_editions(smd: smd, stretta: stretta)

      german = I18n.with_locale(:de) { described_class.for(free.reload) }
      english = I18n.with_locale(:en) { described_class.for(free.reload) }

      expect(german).to have_attributes(smd: [ overture ], stretta: stretta)
      expect(english).to have_attributes(smd: smd, stretta: [ aria ])
    end

    it "keeps both purchasable SMD editions when the German shop no longer sells the work" do
      voice.update!(available_for_sale: false)
      rank_editions(smd: [ choir, pack ], stretta: [ voice ])

      result = I18n.with_locale(:de) { described_class.for(free.reload) }

      expect(result).to have_attributes(smd: [ choir, pack ], stretta: [])
    end

    [nil, "invalid/path", "x-nr-123", "other-nr-999999"].each do |slug|
      it "keeps both SMD editions when the Stretta slug is #{slug.inspect}" do
        voice.update!(partner_slug: slug)
        rank_editions(smd: [ choir, pack ], stretta: [ voice ])

        result = I18n.with_locale(:de) { described_class.for(free.reload) }

        expect(result).to have_attributes(smd: [ choir, pack ], stretta: [])
      end
    end

    it "does not prefer a matching SMD edition whose ID the redirect rejects" do
      choir.update!(external_id: "not-numeric")
      rank_editions(smd: [ choir ], stretta: [ voice ])

      result = I18n.with_locale(:en) { described_class.for(free.reload) }

      expect(result).to have_attributes(smd: [], stretta: [ voice ])
    end

    it "keeps the purchasable Stretta edition when SMD is unavailable in English" do
      choir.update!(available_for_sale: false)
      rank_editions(smd: [ choir ], stretta: [ voice ])

      result = I18n.with_locale(:en) { described_class.for(free.reload) }

      expect(result).to have_attributes(smd: [], stretta: [ voice ])
    end

    it "does not let an unavailable edition decide which partner fits best" do
      voice.update!(available_for_sale: false)
      rank_editions(smd: [ choir ], stretta: [ voice, piano ])

      result = I18n.with_locale(:de) { described_class.for(free.reload) }

      expect(result).to have_attributes(smd: [ choir ], stretta: [])
    end

    it "prefers SMD even in German if only its last edition fits" do
      rank_editions(smd: [ pack, choir ], stretta: [ piano ])

      result = I18n.with_locale(:de) { described_class.for(free.reload) }

      expect(result).to have_attributes(smd: [ pack, choir ], stretta: [])
    end

    it "prefers Stretta even in English if only its first edition fits" do
      rank_editions(smd: [ pack ], stretta: [ voice, piano ])

      result = I18n.with_locale(:en) { described_class.for(free.reload) }

      expect(result).to have_attributes(smd: [], stretta: [ voice, piano ])
    end
  end

  it "shows both when they are editions of different works" do
    smd = create(:score, :smd, title: "Casta Diva", main_instrument: "Piano")
    stretta = create(:score, :stretta, title: "Norma Overture", instruments: "Voice")
    ScoreSmdMatch.create!(score: free, smd_score: smd, rank: 1)
    ScoreStrettaMatch.create!(score: free, stretta_score: stretta, rank: 1)

    result = described_class.for(free.reload)

    expect(result.smd).to eq([ smd ])
    expect(result.stretta).to eq([ stretta ])
  end

  it "leaves a single partner's editions untouched" do
    smd = create(:score, :smd, title: "Casta Diva", main_instrument: "Piano")
    ScoreSmdMatch.create!(score: free, smd_score: smd, rank: 1)

    expect(described_class.for(free.reload)).to have_attributes(smd: [ smd ], stretta: [])
  end
end
