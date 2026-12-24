require "rails_helper"

RSpec.describe "Grouped parts on a score page", type: :request do
  def smd_part(suffix, **attributes)
    title = ["March", suffix].compact.join(" - ")
    create(:score, :smd, title: title, group_key: "march", **attributes)
  end

  def navigation(score, locale: nil)
    get score_path(id: score.id, locale: locale)
    expect(response).to have_http_status(:success)
    Nokogiri::HTML(response.body).at_css(".grouped-parts")
  end

  def chip_labels(block)
    block.css("a").map { |link| link.text.strip }
  end

  let(:current) { smd_part("Flute 1") }
  let(:folio) { { group_key: nil, thumbnail_url: "https://example.test/hl-12345-md.jpg" } }

  it "links only editions and parts that actually group under the same folio" do
    attrs = folio.merge(smd_category: "Concert Band")
    flute = smd_part("Flute", **attrs)
    edition = smd_part(nil, **attrs)
    full = smd_part("Full  Score (Level 2)", **attrs)
    pack = smd_part("Full Score & Parts", **attrs)
    score = smd_part("Score", **attrs)
    drums = smd_part("Drum Set", **attrs)
    ["Score and Parts", "Score & Parts", "Set of Parts", " Full Score"].each { |name| smd_part(name, **attrs) }
    smd_part("Conductor Score", **attrs, thumbnail_url: "https://example.test/hl-456-md.jpg")

    BackfillGroupKeysJob.perform_now

    block = navigation(flute, locale: :de)
    expected = [edition, full, pack, score, drums].map { |part| score_path(id: part.id, locale: :de) }
    expect(block.css("a").map { |link| link["href"] }).to eq(expected)
    expect(chip_labels(block)).to eq(["Ausgabe ansehen", "Gesamtpartitur (Level 2)", "Partitur und Stimmen", "Partitur", "Drum Set"])
  end

  { "Score & Parts" => "Partitur und Stimmen", "Set of Parts" => "Stimmensatz" }.each do |suffix, label|
    it "recognizes a refreshed #{suffix} title until the next grouping run" do
      flute = smd_part("Flute", **folio)
      pack = smd_part("Full Score & Parts", **folio)
      smd_part("Bass", **folio)
      BackfillGroupKeysJob.perform_now
      pack.update!(title: "March - #{suffix}")

      expect(chip_labels(navigation(flute.reload, locale: :de))).to eq([label, "Bass"])
    end
  end

  it "keeps the same targets in the same order when two translations coincide" do
    full = smd_part("Full Score")
    score = smd_part("Score")
    bass = smd_part("Bass")
    expected = [full, score, bass].map { |part| score_path(id: part.id) }
    expect(navigation(current).css("a").map { |link| link["href"] }).to eq(expected)

    allow(I18n).to receive(:translate).and_call_original
    allow(I18n).to receive(:translate).with("score.smd_parts.full_score", any_args).and_return("Score")

    block = navigation(current)
    expect(chip_labels(block)).to eq(%w[Score Score Bass])
    expect(block.css("a").map { |link| link["href"] }).to eq(expected)
  end

  it "keeps distinct full-score qualifiers, using only the final suffix" do
    smd_part("FULL SCORE (SATB)")
    smd_part("Full Score  ( SSA )")
    smd_part("Pt.3 - Full Score (Mvmt. IV)")
    smd_part("Full Score - Violin 1")

    expect(chip_labels(navigation(current))).to eq(["Full score (SATB)", "Full score (SSA)", "Full score (Mvmt. IV)", "Violin 1"])
    expect(chip_labels(navigation(current, locale: :de))).to eq(["Gesamtpartitur (SATB)", "Gesamtpartitur (SSA)",
                                                               "Gesamtpartitur (Mvmt. IV)", "Violin 1"])
  end

  it "does not promote partial matches or interpret other separators as part boundaries" do
    names = ["Bass", "Conductor", "Conductor Notes", "Full Performance", "Full Score ( )", "Full Score – Flute",
             "Percussion Score", "Piano/Conductor"]
    names.each { |name| smd_part(name) }
    block = navigation(current, locale: :de)
    expect(block.css(".grouped-parts__chips").size).to eq(1)
    expect(chip_labels(block)).to eq(names)
  end

  it "links each active sibling once, distinguishing both conductor scores before nine remaining parts" do
    edition = smd_part(nil, is_group_representative: true, price_usd: 90)
    conductor = smd_part("Conductor Score")
    full_conductor = smd_part("Conductor Score (Full Score)")
    brass = (1..7).map { |n| smd_part("Trumpet #{n}") }
    clarinet = smd_part("Clarinet")
    performance = smd_part("Full Performance")
    smd_part("Full Score", deleted_at: Time.current)
    smd_part("Viola", group_key: "another arrangement")

    block = navigation(current, locale: :de)
    expect(block.at_css(".grouped-parts__header").text).to include("Weitere Ausgaben und Stimmen")
    expect(block.at_css(".grouped-parts__count").text).to eq("12")
    expect(block.css("h4").map { |heading| heading.text.strip }).to eq(%w[Blechbläser Holzbläser Sonstige])
    expect(chip_labels(block).first(3)).to eq(["Ausgabe ansehen", "Dirigierpartitur", "Dirigierpartitur (Gesamtpartitur)"])
    expect(block.css('[data-controller~="buy-redirect"]')).to be_empty
    expected = [edition, conductor, full_conductor, *brass, clarinet, performance]
    expect(block.css("a").map { |link| link["href"] }).to eq(expected.map { |part| score_path(id: part.id, locale: :de) })
  end

  ["Conductor's Score", "Conductor’s Score"].each do |suffix|
    it "links #{suffix} before nine grouped instrument parts" do
      conductor = smd_part(suffix)
      (1..9).each { |n| smd_part("Bassoon #{n}") }

      block = navigation(current, locale: :de)
      expect(chip_labels(block).first).to eq("Dirigierpartitur")
      expect(block.at_css("a")["href"]).to eq(score_path(id: conductor.id, locale: :de))
      expect(block.css(".grouped-parts__families a").size).to eq(9)
    end
  end

  it "promotes the only other full score and edition, leaving eight parts flat" do
    smd_part(nil)
    smd_part("Full Score")
    names = (1..8).map { |n| "Bassoon #{n}" }
    names.each { |name| smd_part(name) }

    block = navigation(smd_part("Full Score"))
    expect(block.css("h4")).to be_empty
    expect(chip_labels(block)).to eq(["View edition", "Full score", *names])
  end

  it "promotes only the distinct score, leaving all eight other links in the flat list" do
    editions = [smd_part(nil, price_usd: 10), smd_part(nil, price_usd: 25, is_group_representative: true)]
    scores = [smd_part("Full Score"), smd_part("Full Score")]
    qualified = smd_part("Full Score (SSA)")
    strings = %w[Bass Cello Harp Viola].map { |name| smd_part(name) }

    [[nil, "View edition", "Full score (SSA)"], [:de, "Ausgabe ansehen", "Gesamtpartitur (SSA)"]].each do |locale, edition, label|
      block = navigation(current, locale: locale)
      expect(block.css("h4")).to be_empty
      expect(block.css("a").size).to eq(9)
      main, rest = block.css(".grouped-parts__chips")
      expect(chip_labels(main)).to eq([label])
      expect(main.at_css("a")["href"]).to eq(score_path(id: qualified.id, locale: locale))
      full = locale == :de ? "Gesamtpartitur" : "Full score"
      expect(chip_labels(rest)).to eq([full, full, edition, edition, "Bass", "Cello", "Harp", "Viola"])
      expected = (editions + scores + strings).map { |part| score_path(id: part.id, locale: locale) }
      expect(rest.css("a").map { |link| link["href"] }).to match_array(expected)
    end
  end

  it "keeps both conductor scores in the first family and ambiguous editions in Other at nine links" do
    editions = [smd_part(nil), smd_part(nil)]
    scores = [smd_part("Conductor Score"), smd_part("Conductor’s  Score")]
    names = ["Cello", "Electric Bass", "Harp", "Viola", "Violin"]
    strings = names.map { |name| smd_part(name) }

    block = navigation(current, locale: :de)
    expect(block.css("h4").map { |heading| heading.text.strip }).to eq(%w[Partituren Saiteninstrumente Sonstige])
    expect(block.css(".grouped-parts__count").text).to eq("9")
    expect(chip_labels(block)).to eq(["Dirigierpartitur", "Dirigierpartitur", *names, "Ausgabe ansehen", "Ausgabe ansehen"])
    expected = (editions + scores + strings).map { |part| score_path(id: part.id, locale: :de) }
    expect(block.css(".grouped-parts__families a").map { |link| link["href"] }).to match_array(expected)
    expect(navigation(current).css("h4").map { |heading| heading.text.strip }).to eq(%w[Scores Strings Other])
  end

  it "keeps contradictory audio listings linked without calling them scores or editions" do
    title = "March (arr. Smith)"
    category = "SATB Choir Audio - Full Performance"
    attrs = folio.merge(smd_category: category)
    audio = create(:score, :smd, title: title, **attrs)
    full = create(:score, :smd, title: "#{title} - Full Score", **attrs)
    flute = create(:score, :smd, title: "#{title} - Flute", **folio)
    (1..7).each { |n| create(:score, :smd, title: "#{title} - Violin #{n}", **folio) }

    BackfillGroupKeysJob.perform_now

    block = navigation(flute)
    expect(block.css("h4").map { |heading| heading.text.strip }).to eq(%w[Strings Other])
    expect(chip_labels(block).last(2)).to eq([category, category])
    expect(block.css("a").map { |link| link["href"] }.last(2)).to eq([score_path(id: audio.id), score_path(id: full.id)])
  end

  it "does not promote missing titles or blank suffixes, and keeps nonempty neutral links" do
    missing = smd_part("Trumpet")
    missing.update_column(:title, nil)
    blank = smd_part("   ")
    full = smd_part("Full Score", smd_category: nil)

    block = navigation(current)
    main, rest = block.css(".grouped-parts__chips")
    expect(chip_labels(main)).to eq(["Full score"])
    expect(chip_labels(rest)).to eq(["View edition", "View edition"])
    expect(block.css("a").map { |link| link["href"] }).to eq([full, missing, blank].map { |part| score_path(id: part.id) })
  end

  it "does not present a group of performances as scores for a single arrangement" do
    names = (1..9).map { |n| "Full Performance for Piece #{n}" }
    names.each { |name| smd_part(name) }

    block = navigation(smd_part("Alto Dominant for Piece 1"))
    expect(block.at_css(".grouped-parts__header").text).to include("Other editions and parts")
    expect(block.css("h4").map { |heading| heading.text.strip }).to eq(["Other"])
    expect(chip_labels(block)).to eq(names)
  end

  it "keeps an ungrouped choir edition separate from the identically titled instrumental pack" do
    title = "March (arr. Smith)"
    choir = create(:score, :smd, title: title, smd_category: "SATB Choir", **folio)
    pack = create(:score, :smd, title: title, smd_category: "Choir Instrumental Pak", **folio)
    guitar = create(:score, :smd, title: "#{title} - Guitar", smd_category: "Choir Instrumental Pak", **folio)

    BackfillGroupKeysJob.perform_now

    expect(navigation(choir)).to be_nil
    block = navigation(guitar)
    expect(chip_labels(block)).to eq(["View edition"])
    expect(block.at_css("a")["href"]).to eq(score_path(id: pack.id))
  end

  it "shows a lone representative score without a set promise or an empty list of parts" do
    full = smd_part("Full Score", is_group_representative: true, price_usd: 95)

    block = navigation(current)
    expect(block.css(".grouped-parts__chips").size).to eq(1)
    expect(chip_labels(block)).to eq(["Full score"])
    expect(block.at_css("a")["href"]).to eq(score_path(id: full.id))
  end

  it "does not promote a representative instrument part or link back to the current edition" do
    smd_part("Trumpet", is_group_representative: true, price_usd: 75)
    smd_part("Bassoon")

    block = navigation(smd_part(nil))
    expect(chip_labels(block)).to eq(%w[Bassoon Trumpet])
  end

  it "omits the navigation without active siblings" do
    smd_part(nil, deleted_at: Time.current)
    expect(navigation(current)).to be_nil
  end

  it "keeps the existing Stretta score family when nine siblings are grouped" do
    score = create(:score, :stretta, title: "March", group_key: "stretta:march")
    names = ["Full Score", *(1..8).map { |n| "Violin #{n}" }]
    names.each do |name|
      create(:score, :stretta, title: "March", group_key: score.group_key, stretta_metadata: { "itemtype" => name })
    end

    block = navigation(score, locale: :de)
    expect(block.css("h4").map { |heading| heading.text.strip }).to eq(%w[Score Strings])
    expect(chip_labels(block)).to match_array(names)
  end

  it "keeps Stretta item types and its existing fallback for bare titles" do
    score = create(:score, :stretta, title: "March", group_key: "stretta:march")
    create(:score, :stretta, title: "March A", group_key: score.group_key, stretta_metadata: { "itemtype" => "Violinstimme" })
    create(:score, :stretta, title: "March B", group_key: score.group_key)

    block = navigation(score, locale: :de)
    expect(block.at_css(".grouped-parts__header").text).to include("Weitere Stimmen")
    expect(chip_labels(block)).to eq(%w[Violinstimme Stimmensatz])
  end
end
