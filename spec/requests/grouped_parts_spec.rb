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
      expect(chip_labels(rest)).to eq([edition, edition, "Bass", "Cello", "Full Score", "Full Score", "Harp", "Viola"])
      expected = (editions + scores + strings).map { |part| score_path(id: part.id, locale: locale) }
      expect(rest.css("a").map { |link| link["href"] }).to match_array(expected)
    end
  end

  it "counts ambiguous editions and conductor scores toward the nine links grouped by family" do
    editions = [smd_part(nil), smd_part(nil)]
    scores = 2.times.map { smd_part("Conductor Score (Full Score)") }
    names = ["Cello", "Electric Bass", "Harp", "Viola", "Violin"]
    strings = names.map { |name| smd_part(name) }

    block = navigation(current, locale: :de)
    expect(block.css("h4").map { |heading| heading.text.strip }).to eq(%w[Saiteninstrumente Sonstige])
    expect(block.css(".grouped-parts__count").text).to eq("9")
    expect(chip_labels(block)).to eq([*names, "Ausgabe ansehen", "Ausgabe ansehen",
                                      "Conductor Score (Full Score)", "Conductor Score (Full Score)"])
    expected = (editions + scores + strings).map { |part| score_path(id: part.id, locale: :de) }
    expect(block.css(".grouped-parts__families a").map { |link| link["href"] }).to match_array(expected)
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
    choir = smd_part(nil, group_key: nil, smd_category: "SATB Choir")
    pack = smd_part(nil, smd_category: "Choir Instrumental Pak")

    expect(navigation(choir)).to be_nil
    block = navigation(smd_part("Guitar", smd_category: "Choir Instrumental Pak"))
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
