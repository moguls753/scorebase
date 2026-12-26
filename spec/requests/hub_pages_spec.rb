# frozen_string_literal: true

require "rails_helper"
require "active_record/testing/query_assertions"

RSpec.describe "HubPages" do
  describe "hub copy" do
    let(:score_attributes) do
      { composer: "Muster, Clara", instruments: "Piano", genre: "Motet", genre_status: "normalized",
        period: "Baroque", pedagogical_grade: "Grade 1", tags: "Christmas", voicing: "SATB" }
    end

    before do
      ComposerMapping.create!(original_name: "Muster, Clara", normalized_name: "Muster, Clara")
      create_list(:score, 10, :stretta, **score_attributes)
    end

    def expect_neutral_copy(path, count, names)
      get path
      expect(response).to have_http_status(:ok)

      doc = Nokogiri::HTML(response.body)
      hero = doc.at_css(".hub-hero")
      title = doc.at_css("title").text
      description = doc.at_css('meta[name="description"]')["content"]

      expect(hero.at_css("h1").text).to include(*names)
      expect(hero.at_css(".hero-subtitle").text).to include(count.to_s)
      expect(title).to include(*names)
      expect(description).to include(count.to_s, *names)
      [hero.text.squish, title, description].each do |text|
        expect(text).not_to match(/\bfree\b|kostenlos|gratis/i)
      end
      expect(doc.at_css('meta[property="og:title"]')["content"]).to eq(title)
      expect(doc.at_css('meta[property="og:description"]')["content"]).to eq(description)
    end

    [
      ["/piano/beginner", "Beginner Piano Sheet Music", "Beginner"],
      ["/de/piano/beginner", "Noten für Klavier — Anfänger", "Anfänger"]
    ].each do |path, title, level|
      it "uses the localized title as the heading and labels the score count on #{path}" do
        get path
        doc = Nokogiri::HTML(response.body)
        expect(doc.at_css("title").text).to eq(title)
        expect(doc.at_css(".hub-hero h1").text.strip).to eq(title)
        expect(doc.at_css(".hero-subtitle").text).to include(level)
      end
    end

    [
      ["", "Piano", "Motet", "Baroque", "Beginner", "Christmas"],
      ["/de", "Klavier", "Motette", "Barock", "Anfänger", "Weihnacht"]
    ].each do |prefix, instrument, genre, period, level, christmas|
      {
        "/composers/muster-clara" => ["Muster, Clara"],
        "/genres/motet" => [genre],
        "/instruments/piano" => [instrument],
        "/periods/baroque" => [period],
        "/composers/muster-clara/piano" => ["Muster, Clara", instrument],
        "/genres/motet/piano" => [genre, instrument],
        "/periods/baroque/piano" => [period, instrument],
        "/piano/beginner" => [instrument, level],
        "/christmas" => [christmas],
        "/christmas/choir" => [christmas, "SATB"],
        "/christmas/piano" => [christmas, instrument]
      }.each do |path, names|
        it "describes #{prefix}#{path} with only paid scores" do
          expect_neutral_copy(prefix + path, 10, names)
        end

        it "describes #{prefix}#{path} with both paid and free scores" do
          create(:score, :pdmx, **score_attributes)
          expect_neutral_copy(prefix + path, 11, names)
        end
      end
    end
  end

  describe "GET /periods/romantic" do
    it "paginates tied cards across period variants without repeating or skipping scores" do
      scores = create_list(:score, 30, period: "Romantic", views: 10)
      scores << create(:score, period: "Late Romantic", views: 10, title: "Late Waltz")
      create(:score, period: "Modern", views: 100)

      titles = [1, 2].flat_map do |page|
        get period_path(slug: "romantic", page: page)
        expect(response).to have_http_status(:success)
        Nokogiri::HTML(response.body).css("turbo-frame#scores a.mm-card h3").map { |h| h.text.strip }
      end
      expect(titles).to eq(scores.reverse.map(&:title))

      get period_path(slug: "romantic", q: "Waltz")
      expect(Nokogiri::HTML(response.body).css("a.mm-card h3").map { |h| h.text.strip }).to eq(["Late Waltz"])
    end
  end

  describe "GET /christmas" do
    it "counts only visible matches and paginates tied popular cards in ID order" do
      scores = create_list(:score, 30, tags: "preCHRISTMAS", views: 10)
      scores.unshift(create(:score, title: "Christmastide", group_key: "work", is_group_representative: true, views: 20))
      create(:score, title: "Christmas Part", group_key: "work")
      create(:score, title: "Christmas Duplicate", duplicate_of: scores.first)
      create(:score, title: "Christmas Past", deleted_at: 1.day.ago)
      create(:score, title: "Winter Song", tags: nil)

      scores.each_slice(30).with_index(1) do |expected, page|
        get christmas_path(locale: :de, page: page)
        html = Nokogiri::HTML(response.body)
        expect(html.at_css(".hero-subtitle span").text).to eq("31")
        expect(html.css("a.mm-card h3").map { |h| h.text.strip }).to eq(expected.map(&:title))
        expect(html.at_css('a[rel="next"]')&.[]("href")).to eq(page == 1 ? "/de/christmas?page=2" : nil)
      end

      get christmas_path(locale: :de, page: 3)
      expect(response).to have_http_status(:not_found)
    end

    it "keeps title, composer and date ties in ID order rather than views order" do
      tied = { title: "Christmas Carol", created_at: 1.day.ago }
      first = create(:score, **tied, views: 1)
      second = create(:score, **tied, views: 20)
      lead = create(:score, title: "A Christmas Prelude", composer: "Adams", views: 0)

      %w[title composer newest].each do |sort|
        get christmas_path(sort: sort)
        links = Nokogiri::HTML(response.body).css("a.mm-card").map { |card| card["href"] }
        expect(links).to eq([lead, first, second].map { |score| score_path(score) })
      end
    end
  end

  describe "GET /christmas/horn" do
    it "checks the live raw threshold, excludes decoys and filters visible cards by title" do
      create(:score, title: "Christmas Air", instruments: "English Horn")
      create_list(:score, 4, tags: "Christmas", instruments: "Horn")
      get "/christmas/horn"
      expect(response).to have_http_status(:not_found)

      create(:score, title: "Christmas Tune", instruments: "Baritone Horn")
      get "/de/christmas/horn", params: { q: "Tune" }
      expect(response).to have_http_status(:success)
      expect(Nokogiri::HTML(response.body).css("a.mm-card h3").map { |h| h.text.strip }).to eq(["Christmas Tune"])
    end
  end

  describe "GET /christmas/choir" do
    it "keeps composer ties in ID order when filtering by title" do
      create(:score, title: "Christmas Day", voicing: "SATB", views: 20)
      create(:score, title: "Christmas Eve", voicing: "SATB", views: 1)
      create(:score, title: "Winter Carol", tags: "Christmas", voicing: "SATB")

      get christmas_choir_path(locale: :de, q: "Christmas", sort: "composer")
      titles = Nokogiri::HTML(response.body).css("a.mm-card h3").map { |h| h.text.strip }
      expect(titles).to eq(["Christmas Day", "Christmas Eve"])
    end

    it "counts raw title and tag matches before deduplication and keeps voicing-only results searchable" do
      create(:score, title: "Winter Carol", tags: "preCHRISTMAS", voicing: "satbb")
      create(:score, title: "Christmastide", instruments: "Double SATB")
      create(:score, title: "Christmas Part", instruments: "SATB", group_key: "part")
      create(:score, title: "Christmas Solo", instruments: "Piano")
      create(:score, title: "Spring Carol", voicing: "SATB")
      create(:score, title: "Christmas Past", voicing: "SATB", deleted_at: 1.day.ago)

      get christmas_choir_path
      html = Nokogiri::HTML(response.body)
      expect(html.at_css(".hero-subtitle span").text).to eq("3")
      expect(html.css("a.mm-card h3").map { |h| h.text.strip }).to contain_exactly("Winter Carol", "Christmastide")

      get christmas_choir_path(q: "Winter")
      html = Nokogiri::HTML(response.body)
      expect(html.at_css("turbo-frame#scores p").text.squish).to start_with("1 / 3")
      expect(html.css("a.mm-card h3").map { |h| h.text.strip }).to eq(["Winter Carol"])
    end
  end

  describe "GET /genres" do
    it "returns success" do
      get genres_path
      expect(response).to have_http_status(:success)
    end

    it "lists genres from the genre field" do
      12.times { create(:score, genre: "Motet", genre_status: "normalized") }

      get genres_path
      expect(response.body).to include("Motet")
    end
  end

  describe "GET /genres/:slug" do
    it "serves a genre in the serve band but keeps it off the index" do
      7.times { create(:score, genre: "Motet", genre_status: "normalized") }

      get genre_path(slug: "motet")
      expect(response).to have_http_status(:success)

      get genres_path
      expect(response.body).not_to include("/genres/motet")
    end

    it "returns success for genre with enough scores" do
      12.times { create(:score, genre: "Motet", genre_status: "normalized") }

      get genre_path(slug: "motet")
      expect(response).to have_http_status(:success)
    end

    it "returns 404 for unknown genre" do
      get genre_path(slug: "nonexistent")
      expect(response).to have_http_status(:not_found)
    end

    it "returns 404 when ?page=N is out of range" do
      12.times { create(:score, genre: "Motet", genre_status: "normalized") }

      get genre_path(slug: "motet", page: 99)
      expect(response).to have_http_status(:not_found)
    end

    it "noindexes page 2 but leaves page 1 indexable and self-canonical" do
      31.times { create(:score, genre: "Motet", genre_status: "normalized") }

      get genre_path(slug: "motet")
      expect(response.body).not_to include('name="robots"')
      expect(response.body).to include('<link rel="canonical" href="http://www.example.com/genres/motet">')

      get genre_path(slug: "motet", page: 2)
      expect(response.body).to include('content="noindex,follow"')
      expect(response.body).not_to include('rel="canonical"')
    end

    it "shows the instrument filter as selected when the param is not slug-cased" do
      12.times { create(:score, genre: "Motet", genre_status: "normalized", instruments: "Organ") }

      get genre_path(slug: "motet", instrument: "Organ")

      selected = Nokogiri::HTML(response.body).at_css("select#filter-instrument option[selected]")
      expect(selected["value"]).to eq("organ")
    end

    it "filters on the multi-word slugs the dropdown emits" do
      12.times { |i| create(:score, title: "Motet #{i}", genre: "Motet", genre_status: "normalized", instruments: "Double Bass") }
      12.times { |i| create(:score, title: "Piano piece #{i}", genre: "Motet", genre_status: "normalized", instruments: "Piano") }

      get genre_path(slug: "motet", instrument: "double-bass")

      expect(response.body).to include("Motet 0")
      expect(response.body).not_to include("Piano piece 0")
    end

    describe "pagination links" do
      def link_href(body, rel)
        Nokogiri::HTML(body).at_css(%(a[rel="#{rel}"]))&.[]("href")
      end

      it "links prev to the bare listing URL with no page param" do
        31.times { create(:score, genre: "Motet", genre_status: "normalized") }

        get genre_path(slug: "motet", page: 2)
        expect(link_href(response.body, "prev")).to eq("/genres/motet")
      end

      it "renders no next link when the last page is exactly full" do
        30.times { create(:score, genre: "Motet", genre_status: "normalized") }

        get genre_path(slug: "motet")
        expect(link_href(response.body, "next")).to be_nil
      end

      it "does not link to an attacker-supplied host" do
        31.times { create(:score, genre: "Motet", genre_status: "normalized") }

        get "/genres/motet?page=2&host=evil.example.com"
        expect(link_href(response.body, "prev")).not_to include("evil.example.com")
      end

      it "carries filter and sort params into the next link" do
        31.times { create(:score, genre: "Motet", genre_status: "normalized", instruments: "Piano") }

        get genre_path(slug: "motet", instrument: "piano", sort: "newest")
        expect(link_href(response.body, "next")).to eq("/genres/motet?instrument=piano&page=2&sort=newest")
      end
    end
  end

  describe "GET /composers" do
    it "reuses the directory until the hub data changes" do
      original_store = HubPagesController.cache_store
      HubPagesController.cache_store = :memory_store
      item = { name: "Bach", slug: "bach", count: 42 }
      allow(HubDataBuilder).to receive(:composers).and_return([item], [item.dup], [item.merge(count: 43)])

      renders = 0
      capture = ->(*args) { renders += 1 if args.last[:identifier].end_with?("_hub_card_simple.html.erb") }
      ActiveSupport::Notifications.subscribed(capture, "render_partial.action_view") do
        3.times { get composers_path }
      end
      expect(renders).to eq(2)
      expect(Nokogiri::HTML(response.body).at_css(".hub-card__count").text.strip).to eq("43")
    ensure
      HubPagesController.cache_store = original_store
    end

    it "returns success" do
      get composers_path
      expect(response).to have_http_status(:success)
    end
  end

  describe "GET /artists" do
    it "returns success" do
      get artists_path
      expect(response).to have_http_status(:success)
    end

    it "lists artists from SMD scores" do
      12.times { create(:score, :smd, artist: "Taylor Swift") }

      get artists_path
      expect(response.body).to include("Taylor Swift")
    end

    it "excludes Klassik-tagged SMD scores (no artist)" do
      12.times { create(:score, :smd_klassik) }

      get artists_path
      expect(response.body).not_to include("Johann Sebastian Bach")
    end
  end

  describe "GET /artists/:slug" do
    it "returns success for artist with enough scores" do
      12.times { create(:score, :smd, artist: "Taylor Swift") }

      get artist_path(slug: "taylor-swift")
      expect(response).to have_http_status(:success)
    end

    it "returns 404 for unknown artist" do
      get artist_path(slug: "nonexistent")
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "GET /instruments" do
    it "returns success" do
      get instruments_path
      expect(response).to have_http_status(:success)
    end
  end

  describe "GET /ensembles" do
    it "returns success with both grouped sections" do
      12.times { create(:score, :smd, smd_category: "Concert Band") }
      12.times { create(:score, :smd, smd_category: "SATB Choir") }

      get ensembles_path
      expect(response).to have_http_status(:success)
      expect(response.body).to include("Bands &amp; Orchestras")
      expect(response.body).to include("Choirs")
      expect(response.body).to include("Concert Band")
      expect(response.body).to include("SATB Choir")
    end

    it "renders the German variant with translated ensemble names" do
      12.times { create(:score, :smd, smd_category: "Concert Band") }

      get ensembles_path(locale: :de)
      expect(response).to have_http_status(:success)
      expect(response.body).to include("Blasorchester")
      expect(response.body).not_to include("Concert Band")
    end
  end

  describe "GET /ensembles/:slug" do
    describe "instrument filter options" do
      include ActiveRecord::Assertions::QueryAssertions

      before do
        allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
      end

      def band_score(instruments, source: :smd, **attributes)
        create(:score, source, smd_category: "Concert Band", composer: "Local Arranger",
               title: "Parade", instruments: instruments, **attributes)
      end

      def option_values(id)
        response.parsed_body.css("select##{id} option").map { |option| option["value"] }.compact_blank
      end

      it "offers exactly the visible instruments for the local composer and title, ignoring the instrument itself" do
        rep = band_score("Flute, English Horn, Harpsichord, Contrabassoon, Cornetto", group_key: "set", is_group_representative: true)
        bass = band_score("Solo Bass, Double Reed", source: :stretta, group_key: "bass", is_group_representative: true, available_for_sale: false)
        band_score("Violin", title: "Overture")
        band_score("Flute, Piano", composer: "Other Arranger")
        band_score("Flute", composer: "Third Arranger", title: "Overture")
        band_score("Trumpet", composer: nil)
        band_score("Organ", group_key: "set", is_group_representative: false)
        band_score("Cello", duplicate_of: rep)
        band_score("Oboe", source: :stretta, group_key: "copy", is_group_representative: true, duplicate_of: rep)
        band_score("Tuba", deleted_at: Time.current)
        band_score("Viola", smd_category: "Orchestra")

        scope = Score.active.deduplicate_arrangements.where(smd_category: "Concert Band", composer: "Local Arranger").search_by_title("parade")
        expected = HubDataBuilder::VALID_INSTRUMENTS.map(&:parameterize).select { |slug| scope.by_instrument(slug).exists? }
        filters = { slug: "concert-band", composer: "local-arranger", q: "parade", genre: "motet" }
        get ensemble_path(**filters, instrument: "flute", locale: :de)

        expect(response.parsed_body.css("#scores a.mm-card").pluck("href")).to eq([score_path(id: rep.id, locale: :de)])
        expect(option_values("filter-instrument")).to eq(expected)
        expect(option_values("mobile-instrument")).to eq(expected)
        expect(response.parsed_body.at_css("#filter-instrument option[selected]").text).to eq("Flöte")
        expect(option_values("filter-composer")).to contain_exactly("local-arranger", "other-arranger")

        get ensemble_path(**filters, instrument: "double-bass", locale: nil), headers: { "Turbo-Frame" => "scores" }
        expect(response.parsed_body.css("#scores a.mm-card").pluck("href")).to eq([score_path(id: bass.id)])
        expect(option_values("filter-instrument")).to eq(expected)
        expect(response.parsed_body.at_css("#scores #filter-instrument option[selected]").text).to eq("Double Bass")
      end

      it "submits the selected composer outside the current top 50 on desktop and mobile" do
        50.times { |i| 2.times { band_score("Trumpet", composer: "Other #{i}") } }
        band_score("Trumpet")
        target = band_score("Flute")
        band_score("Flute", composer: "Someone Else")

        get ensemble_path(slug: "concert-band", composer: "local-arranger", instrument: "trumpet", q: "parade", sort: "title")
        forms = response.parsed_body.css("#scores form").select { |form| form.at_css("select[name=instrument]") }
        expect(forms.size).to eq(2)
        forms.each do |form|
          options = form.css("select[name=composer] option")
          expect(options.pluck("value").compact_blank.size).to eq(51)
          expect(form.at_css("select[name=instrument] option[value=flute]")).to be_present
          fields = form.css("input[type=hidden]").to_h { |input| [input["name"], input["value"]] }
          fields["composer"] = form.at_css("select[name=composer] option[selected]")&.[]("value")
          get form["action"], params: fields.merge("instrument" => "flute"), headers: { "Turbo-Frame" => "scores" }

          expect(response.parsed_body.css("#scores a.mm-card").pluck("href")).to eq([score_path(id: target.id)])
        end
      end

      it "keeps a known composer when only a different composer matches the instrument" do
        5.times { band_score("Piano") }
        band_score("Violin", composer: "Other Arranger")
        ComposerMapping.create!(original_name: "Local Arranger", normalized_name: "Local Arranger")
        filters = { slug: "concert-band", composer: "local-arranger", instrument: "violin" }

        get ensemble_path(**filters)

        expect(response).to have_http_status(:success)
        expect(response.parsed_body.css("#scores a.mm-card")).to be_empty
        expect(option_values("filter-instrument")).to eq(["piano"])
        expect(option_values("filter-composer")).to eq(%w[other-arranger local-arranger])

        get ensemble_path(**filters, page: 2)
        expect(response).to have_http_status(:not_found)
      end

      it "keeps genuine occurrences alongside decoys but never combines words from separate scores" do
        band_score("Flute, Lute, English Horn, Baritone Horn, Harpsichord, Harp")
        band_score("Cornetto, Cornet, Contrabassoon, Bassoon")
        band_score("Double Reed")
        band_score("Solo Bass")
        band_score(nil)

        get ensemble_path(slug: "concert-band")

        expect(option_values("filter-instrument")).to contain_exactly(
          "flute", "lute", "english-horn", "horn", "harpsichord", "harp", "cornet", "contrabassoon", "bassoon"
        )
      end

      it "follows the same local slug winner as the cards, even when the global hub resolves differently" do
        instruments = { "Same-Name" => "piano", "Same Name" => "organ" }
        instruments.each { |name, instrument| 5.times { band_score(instrument, composer: name) } }
        10.times { band_score("Viola", composer: "Same.Name", smd_category: "Orchestra") }
        ComposerMapping.create!(original_name: "Same.Name", normalized_name: "Same.Name")
        expect(HubDataBuilder.find_by_slug(:composers, "same-name")).to eq("Same.Name")

        get ensemble_path(slug: "concert-band", composer: "same-name")

        cards = response.parsed_body.css("#scores a.mm-card p").map { |p| p.text.strip }
        expect(cards.size).to eq(5)
        expect(cards.uniq.size).to eq(1)
        expect(option_values("filter-instrument")).to eq([instruments.fetch(cards.first)])
      end

      it "shares only effectively unfiltered options on a cache miss and hit, ignoring the old key" do
        5.times { band_score("Piano") }
        band_score("Organ", composer: nil)
        5.times { band_score("Viola", composer: "Elsewhere", smd_category: "Orchestra") }
        ComposerMapping.create!(original_name: "Elsewhere", normalized_name: "Elsewhere")
        Rails.cache.write("hub/filters/ensemble/concert-band", { instruments: [], composers: [] })
        expect(HubDataBuilder).not_to receive(:composers)
        facet_queries = /SELECT DISTINCT "scores"\."instruments"|GROUP BY "scores"\."composer"/

        assert_queries_match(facet_queries, count: 2) do
          get ensemble_path(slug: "concert-band", composer: "unknown")
        end
        expect(option_values("filter-instrument")).to eq(%w[piano organ])

        assert_no_queries_match(facet_queries) do
          get ensemble_path(slug: "concert-band", locale: :de)
          expect(option_values("filter-instrument")).to eq(%w[piano organ])
          get ensemble_path(slug: "concert-band", composer: "elsewhere")
          expect(option_values("filter-instrument")).to eq(%w[piano organ])
        end

        get ensemble_path(slug: "concert-band", composer: "local-arranger")
        expect(option_values("filter-instrument")).to eq(["piano"])
      end
    end

    it "returns success and lists reps of that category with buyer-query title" do
      12.times { create(:score, :smd, smd_category: "Concert Band", title: "Concert Band Rep") }

      get ensemble_path(slug: "concert-band")
      expect(response).to have_http_status(:success)
      expect(response.body).to include("Concert Band Sheet Music")
      expect(response.body).to include("Concert Band Rep")
    end

    it "loads all part badges in one query, including active parts outside the category" do
      create_list(:score, 10, :smd, smd_category: "Concert Band")
      %i[smd stretta].each do |source|
        create(:score, source, smd_category: "Concert Band", group_key: source.to_s, is_group_representative: true)
        create(:score, source, group_key: source.to_s, title: "Work - Violin")
        create(:score, source, group_key: source.to_s, title: "Work - Cello", deleted_at: 1.day.ago)
      end
      create(:score, :smd, smd_category: "Concert Band", group_key: "solo", is_group_representative: true)

      queries = []
      capture = ->(*args) { queries << args.last[:sql] if args.last[:sql].match?(/"group_key" (?:IN |= )/) }
      ActiveSupport::Notifications.subscribed(capture, "sql.active_record") do
        get ensemble_path(slug: "concert-band")
      end

      badges = Nokogiri::HTML(response.body).css(".mm-badge--parts")
      expect(badges.map { |badge| badge.text.to_i }).to contain_exactly(1, 2)
      expect(queries.size).to eq(1)
    end

    it "excludes hidden arrangement members and other categories" do
      12.times { create(:score, :smd, smd_category: "Concert Band") }
      create(:score, :smd, smd_category: "Concert Band", group_key: "g",
                           is_group_representative: false, title: "Hidden Member Part")
      create(:score, :smd, smd_category: "SATB Choir", title: "Some Choir Piece")

      get ensemble_path(slug: "concert-band")
      expect(response.body).not_to include("Hidden Member Part")
      expect(response.body).not_to include("Some Choir Piece")
      # The hero @total_count must be the deduped rep count (12), not 13 — a
      # regression dropping deduplicate_arrangements would show a part-inflated count.
      count = response.body[/color-accent\)\] font-bold">(\d[\d,]*)</, 1]
      expect(count).to eq("12")
    end

    it "filters by an SMD arranger resolved against the page's own scope" do
      # Regression: SMD arrangers aren't in the classical composer hub, so the old
      # composer_name_from_slug path resolved to nil -> where(composer: nil) -> empty page.
      8.times { create(:score, :smd, smd_category: "Concert Band", composer: "Michael Brown", title: "MB Chart") }
      4.times { create(:score, :smd, smd_category: "Concert Band", composer: "Jane Doe", title: "JD Chart") }

      get ensemble_path(slug: "concert-band", composer: "michael-brown")

      expect(response).to have_http_status(:success)
      expect(response.body).to include("MB Chart")
      expect(response.body).not_to include("JD Chart")
    end

    it "renders the German variant with a translated heading" do
      12.times { create(:score, :smd, smd_category: "Concert Band") }

      get ensemble_path(slug: "concert-band", locale: :de)
      expect(response).to have_http_status(:success)
      expect(response.body).to include("Blasorchester Noten")
    end

    it "returns 404 below the serve threshold" do
      3.times { create(:score, :smd, smd_category: "Concert Band") }

      get ensemble_path(slug: "concert-band")
      expect(response).to have_http_status(:not_found)
    end

    it "returns 404 for an unknown slug" do
      get ensemble_path(slug: "nonexistent")
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "GET /genres/:genre_slug/:instrument_slug" do
    def motet_with(instruments)
      instruments.each do |instrument|
        12.times { create(:score, genre: "Motet", genre_status: "normalized", instruments: instrument) }
      end
    end

    def instrument_row(body)
      Nokogiri::HTML(body).at_css(%(nav[aria-label="#{I18n.t('hub.common_instruments')}"]))
    end

    it "marks the current instrument and links to its siblings" do
      motet_with(%w[Organ Piano Violin Cello])

      get genre_instrument_path(genre_slug: "motet", instrument_slug: "organ")

      row = instrument_row(response.body)
      current = row.at_css('[aria-current="page"]')
      expect(current.name).to eq("span")
      expect(current.text).to include("Organ")
      expect(row.css("a").map { |a| a["href"] })
        .to contain_exactly("/genres/motet/piano", "/genres/motet/violin", "/genres/motet/cello")
    end

    it "keeps the row wherever the hub itself shows one" do
      motet_with(%w[Organ Piano Violin])

      get genre_instrument_path(genre_slug: "motet", instrument_slug: "organ")

      expect(instrument_row(response.body).css("a").map { |a| a["href"] })
        .to contain_exactly("/genres/motet/piano", "/genres/motet/violin")
    end

    it "keeps working sibling links when hidden parts would lead to a 404" do
      motet_with(%w[Organ Piano])
      create_list(:score, 15, :smd, genre: "Motet", genre_status: "normalized", instruments: "Horn",
                  group_key: "suite", is_group_representative: false)

      get genre_instrument_path(genre_slug: "motet", instrument_slug: "organ")

      expect(instrument_row(response.body).css("a").pluck("href")).to eq(["/genres/motet/piano"])
    end

    it "hides the row when the current instrument leaves fewer than two links" do
      motet_with(%w[Organ Piano])

      get genre_instrument_path(genre_slug: "motet", instrument_slug: "organ")

      expect(instrument_row(response.body)).to be_nil
    end
  end

  describe "GET /composers/:composer_slug/:instrument_slug" do
    # Both hub items must clear THRESHOLD on their own, or find_or_404 fires before
    # the count gate and the example passes for the wrong reason.
    def hub_fixture(bach_on_piano)
      bach_on_piano.times { create(:score, composer: "Bach, Johann Sebastian", instruments: "Piano") }
      (10 - bach_on_piano).times { create(:score, composer: "Bach, Johann Sebastian", instruments: "Violin") }
      10.times { create(:score, composer: "Satie, Erik", instruments: "Piano") }
      ComposerMapping.create!(original_name: "Bach, Johann Sebastian", normalized_name: "Bach, Johann Sebastian")
      ComposerMapping.create!(original_name: "Satie, Erik", normalized_name: "Satie, Erik")
    end

    # Between the two thresholds the page leaves the sitemap but must still render:
    # 404ing it would deindex a URL that returns on the next import.
    it "keeps serving a combination that dropped below the sitemap threshold" do
      hub_fixture(7)

      get composer_instrument_path(composer_slug: "bach-johann-sebastian", instrument_slug: "piano")
      expect(response).to have_http_status(:success)
    end

    it "returns 404 below the serve threshold" do
      hub_fixture(3)

      get composer_instrument_path(composer_slug: "bach-johann-sebastian", instrument_slug: "piano")
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "cached instrument and ensemble hubs" do
    before do
      allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    end

    def hub_counts_for(path)
      counts = []
      capture = lambda do |event|
        sql = event.payload[:sql]
        next if event.payload[:cached] || !sql.start_with?("SELECT COUNT(*)")
        counts << sql if sql.match?(/scores_instruments_fts|smd_category|pedagogical_grade/)
      end
      ActiveSupport::Notifications.subscribed(capture, "sql.active_record") { get path }
      expect(response).to have_http_status(:success)
      counts
    end

    it "runs one exact count on a detail miss and none on a hit, but still rejects stale listings" do
      scores = create_list(:score, 10, :smd, instruments: "Piano", pedagogical_grade: "Grade 4", smd_category: "Concert Band")
      HubDataBuilder.instruments
      HubDataBuilder.ensembles
      paths = [instrument_path(slug: "piano"), ensemble_path(slug: "concert-band"), "/piano/intermediate"]
      paths.each do |path|
        expect(hub_counts_for(path).size).to eq(1)
        expect(hub_counts_for(path)).to be_empty
      end

      scores.last(6).each(&:soft_delete!)
      paths.each do |path|
        get path
        expect(response).to have_http_status(:not_found)
      end

      create(:score, instruments: "Piano", pedagogical_grade: "Grade 1")
      get instrument_path(slug: "piano")
      expect(response).to have_http_status(:success)
      get "/piano/intermediate"
      expect(response).to have_http_status(:not_found)
      create(:score, instruments: "Piano", pedagogical_grade: "Grade 4")
      get "/piano/intermediate"
      expect(response).to have_http_status(:success)
    end

    it "uses the cached size only for planning, never to skip live filters, sorting or pagination" do
      create_list(:score, 10, instruments: "Piano", title: "Zulu", views: 10)
      create(:score, instruments: "Piano", title: "Adagio", views: 1)
      Rails.cache.write("hub/count/instrument/piano", 20_000)
      titles = -> { Nokogiri::HTML(response.body).css("a.mm-card h3").map { |h| h.text.strip } }

      get "/instruments/piano"
      expect(titles.call.last).to eq("Adagio")
      get "/instruments/piano", params: { sort: "title" }
      expect(titles.call.first).to eq("Adagio")
      get "/instruments/piano", params: { q: "Adagio" }
      expect(titles.call).to eq(["Adagio"])
      get "/instruments/piano", params: { page: 2 }
      expect(response).to have_http_status(:not_found)
    end

    it "keeps tied popular scores in order across difficulty pages and applies filters" do
      scores = create_list(:score, 60, instruments: "Piano", pedagogical_grade: "Grade 4", views: 10)
      scores << create(:score, instruments: "Piano", pedagogical_grade: "Grade 3-4", views: 10, title: "Late Waltz")
      create(:score, instruments: "Piano", pedagogical_grade: "Grade 1", views: 100)

      scores.reverse.each_slice(30).with_index(1) do |expected, page|
        counts = hub_counts_for("/piano/intermediate?page=#{page}")
        expect(counts).to be_empty if page > 1
        frame = Nokogiri::HTML(response.body).at_css("turbo-frame#scores")
        expect(frame.css("a.mm-card h3").map { |h| h.text.strip }).to eq(expected.map(&:title))
        expect(frame.at_css('a[rel="next"]')["href"]).to eq("/piano/intermediate?page=3") if page == 2
      end

      get "/piano/intermediate", params: { q: "Waltz" }
      expect(Nokogiri::HTML(response.body).css("a.mm-card h3").map { |h| h.text.strip }).to eq(["Late Waltz"])
      get "/piano/intermediate", params: { q: "Waltz", page: 2 }
      expect(response).to have_http_status(:not_found)
    end

    [[30, 1, 30], [31, 2, 1], [60, 2, 30]].each do |count, last_page, last_size|
      it "ends Piano Intermediate pagination at #{count} visible cards" do
        piano = { instruments: "Piano", pedagogical_grade: "Grade 4" }
        create_list(:score, count, **piano)
        create(:score, **piano, group_key: "hidden")

        get "/de/piano/intermediate", params: { page: last_page }, headers: { "Turbo-Frame" => "scores" }
        frame = Nokogiri::HTML(response.body).at_css("turbo-frame#scores")
        expect(frame.css("a.mm-card").size).to eq(last_size)
        expect(frame.at_css('a[rel="next"]')).to be_nil

        get "/de/piano/intermediate", params: { page: last_page + 1 }
        expect(response).to have_http_status(:not_found)
      end
    end

    it "requires five visible cards for combinations but five active scores for difficulty" do
      ComposerMapping.create!(original_name: "Fixture", normalized_name: "Fixture")
      scores = create_list(:score, 5, composer: "Fixture", instruments: "Piano", pedagogical_grade: "Grade 1",
                           genre: "Pop", genre_status: "normalized", period: "Late Romantic")
      paths = %w[/composers/fixture/piano /genres/pop/piano /periods/romantic/piano]
      paths.each do |path|
        get path
        expect(response).to have_http_status(:success)
      end

      scores.last.update!(duplicate_of: scores.first)
      paths.each do |path|
        get path
        expect(response).to have_http_status(:not_found)
      end

      get "/piano/beginner"
      expect(response).to have_http_status(:success)
      html = Nokogiri::HTML(response.body)
      expect(html.at_css(".hero-subtitle span").text).to eq("5")
      expect(html.css("turbo-frame#scores a.mm-card").size).to eq(4)
    end

    it "keeps localized canonicals and paginates sorted cards without indexing later pages" do
      31.downto(1) { |i| create(:score, instruments: "Piano", title: format("Piece %02d", i)) }

      { "/instruments/piano" => "Piano", "/de/instruments/piano" => "Klavier" }.each do |path, name|
        get path, params: { sort: "title" }
        html = Nokogiri::HTML(response.body)
        expect(html.at_css(".hub-hero h1").text.strip).to eq(name)
        expect(html.at_css('meta[name="robots"]')).to be_nil
        expect(html.at_css('link[rel="canonical"]')["href"]).to eq("http://www.example.com#{path}")
        expect(html.css("link[hreflang]").map { |link| link["hreflang"] }).to contain_exactly("en", "de", "x-default")
        expect(html.css("turbo-frame#scores a.mm-card").size).to eq(30)
        expect(html.at_css('a[rel="next"]')["href"]).to eq("#{path}?page=2&sort=title")

        get path, params: { page: 2, sort: "title" }
        html = Nokogiri::HTML(response.body)
        expect(html.at_css('meta[name="robots"]')["content"]).to eq("noindex,follow")
        expect(html.css('link[rel="canonical"], link[hreflang], a[rel="next"]')).to be_empty
        expect(html.at_css('a[rel="prev"]')["href"]).to eq("#{path}?sort=title")
        expect(html.css("turbo-frame#scores h3").map { |h| h.text.strip }).to eq(["Piece 31"])
      end
    end

    it "does not serve cached unfiltered options on filtered HTML or Turbo requests" do
      12.times { create(:score, composer: "Bach, Johann Sebastian", instruments: "Piano", genre: "Fugue", genre_status: "normalized") }
      12.times { create(:score, composer: "Satie, Erik", instruments: "Piano", genre: "Motet", genre_status: "normalized") }
      ComposerMapping.create!(original_name: "Bach, Johann Sebastian", normalized_name: "Bach, Johann Sebastian")
      ComposerMapping.create!(original_name: "Satie, Erik", normalized_name: "Satie, Erik")

      get instrument_path(slug: "piano")
      expect(response.body).to include("motet")

      filtered_path = instrument_path(slug: "piano", composer: "bach-johann-sebastian")
      get filtered_path
      expect(response.body).not_to include("motet")

      get filtered_path, headers: { "Turbo-Frame" => "scores" }
      options = Nokogiri::HTML(response.body).css("turbo-frame#scores #filter-genre option")
      expect(options.map { |option| option["value"] }).to contain_exactly("", "fugue")
    end
  end
end
