require 'rails_helper'

RSpec.describe 'Scores' do
  # Two-view homepage (docs/homepage-two-view-spec.md §8): a bare request renders
  # the indexable LANDING (hero + browse doors, no score grid); a request carrying
  # a query or any filter/source/key/time trigger renders the noindex RESULTS view
  # (grid + sticky bar inside turbo-frame#scores).
  describe 'GET /scores (two-view homepage)' do
    def parsed(body)
      Nokogiri::HTML(body)
    end

    context 'landing (no query, no search trigger)' do
      it 'renders the hero, all six browse doors and the Smart Search teaser, with no results frame' do
        get root_path

        expect(response).to have_http_status(:success)
        expect(response.body).to include(I18n.t('search.hero_title_line1'))
        %w[composers artists instruments genres periods ensembles].each do |door|
          expect(response.body).to include(ERB::Util.html_escape(I18n.t("search.browse_#{door}")))
        end
        expect(response.body).to include(composers_path, periods_path, ensembles_path)
        expect(response.body).to include(I18n.t('smart_search_teaser.name'))
        expect(response.body).not_to include('<turbo-frame id="scores"')
      end

      it 'never leaks a score-card grid onto the landing (copyright / no popularity cards)' do
        leak = create(:score, title: 'Grid Leak Sonata')

        get root_path

        expect(response.body).not_to include("/scores/#{leak.id}")
        expect(response.body).not_to include('Grid Leak Sonata')
      end

      it 'stays indexable (emits no robots meta)' do
        get root_path

        expect(response.body).not_to include('name="robots"')
      end

      it 'pairs the homepage with /de, not /de/, so the hreflang cluster is reciprocal' do
        get root_path

        expect(response.body).to include('hreflang="de" href="http://www.example.com/de"')
      end

      it 'renders the landing for a bare /scores too' do
        get scores_path

        expect(response.body).to include(I18n.t('search.or_explore'))
        expect(response.body).not_to include('<turbo-frame id="scores"')
      end
    end

    context 'results (query, filter, or source/key/time trigger)' do
      it 'renders the grid inside turbo-frame#scores and echoes the query into the compact bar' do
        score = create(:score, title: 'Ave Verum')

        get scores_path(q: 'Ave')

        expect(response).to have_http_status(:success)
        expect(response.body).to include('Ave Verum', "/scores/#{score.id}", '<turbo-frame id="scores"')
        query_field = parsed(response.body).at_css('input[type="search"][name="q"]')
        expect(query_field['value']).to eq('Ave')
      end

      it 'is noindex,follow and sheds the landing chrome' do
        get scores_path(q: 'somequerywithnohits')

        expect(response.body).to include('noindex,follow')
        expect(response.body).not_to include(I18n.t('search.or_explore'))
      end

      it 'emits no canonical or hreflang alongside noindex' do
        get scores_path(instrument: 'piano')

        expect(response.body).to include('noindex,follow')
        expect(response.body).not_to include('rel="canonical"')
        expect(response.body).not_to include('rel="alternate" hreflang')
      end

      it 'filters by voicing and rejects invalid voicing params' do
        create(:score, title: 'Solo Piece', num_parts: 1)
        create(:score, title: 'Quartet Piece', num_parts: 4)

        get scores_path(voicing: 'solo')
        expect(response.body).to include('Solo Piece')
        expect(response.body).not_to include('Quartet Piece')

        get scores_path(voicing: 'invalid_garbage_123')
        expect(response.body).not_to include('Solo Piece')
      end

      it 'renders results for a filter-only deep link' do
        create(:score, title: 'Piano Prelude', instruments: 'Piano')

        get scores_path(instrument: 'piano')

        expect(response.body).to include('<turbo-frame id="scores"')
        expect(response.body).not_to include(I18n.t('search.or_explore'))
      end

      it 'keeps period-only popularity ties stable without losing filtered counts or search terms' do
        scores = create_list(:score, 24, period: 'Contemporary', views: 5)
        latest = create(:score, title: 'New Suite', period: 'Modern', views: 5)
        create(:score, period: 'Modern', group_key: 'hidden', views: 100)
        create(:score, title: 'Older Suite', period: 'Classical', views: 100)

        get scores_path(period: 'Modern')
        html = parsed(response.body)
        expect(html.at_css('#scores-results-heading span').text).to eq('26')
        expect(html.at_css('a.mm-card h3').text.strip).to eq(latest.title)

        get scores_path(period: 'Modern', sort: 'popularity', page: 2)
        expect(parsed(response.body).css('a.mm-card h3').map { |h| h.text.strip }).to eq([scores.first.title])

        get scores_path(period: 'Modern', q: 'Suite')
        expect(parsed(response.body).css('a.mm-card h3').map { |h| h.text.strip }).to eq([latest.title])
      end

      it 'treats source as a trigger and filters by it' do
        create(:score, :cpdl, title: 'Cpdl Motet')
        create(:score, :pdmx, title: 'Pdmx Sonata')

        get scores_path(source: 'cpdl')

        expect(response.body).to include('Cpdl Motet')
        expect(response.body).not_to include('Pdmx Sonata')
        expect(response.body).not_to include(I18n.t('search.or_explore'))
      end

      it 'treats key and time signature as search triggers (results, not landing)' do
        get scores_path(key: 'G')
        expect(response.body).to include('<turbo-frame id="scores"')
        expect(response.body).not_to include(I18n.t('search.or_explore'))

        get scores_path(time: '4/4')
        expect(response.body).to include('<turbo-frame id="scores"')
        expect(response.body).not_to include(I18n.t('search.or_explore'))
      end

      it 'carries the source trigger into a sort refinement via a hidden field' do
        get scores_path(source: 'cpdl', sort: 'newest')

        sort_forms = parsed(response.body).css('form').select { |f| f.at_css('select[name="sort"]') }
        expect(sort_forms).to be_present
        carried = sort_forms.any? do |f|
          hidden = f.at_css('input[type="hidden"][name="source"]')
          hidden && hidden['value'] == 'cpdl'
        end
        expect(carried).to be(true)
      end

      it 'sorts without dropping matches' do
        create(:score, title: 'Piece One')
        create(:score, title: 'Piece Two')

        get scores_path(q: 'piece', sort: 'newest')

        expect(response).to have_http_status(:success)
        expect(response.body).to include('Piece One', 'Piece Two')
      end

      it 'returns 404 for out-of-range pagination inside the results branch' do
        25.times { |i| create(:score, title: "Piece #{i}") }

        get scores_path(q: 'Piece', page: 9999)

        expect(response).to have_http_status(:not_found)
      end

      it 'returns the landing (200) for a bare out-of-range page — the 404 is scoped to results' do
        get scores_path(page: 9999)

        expect(response).to have_http_status(:success)
        expect(response.body).to include(I18n.t('search.or_explore'))
      end

      it 'renders the zero-results empty state (200, not 404, not a blank grid)' do
        create(:score, title: 'Something Else')

        get scores_path(q: 'zzzznomatch')

        expect(response).to have_http_status(:success)
        expect(response.body).to include(
          I18n.t('hub.no_scores_found'),
          I18n.t('smart_search_teaser.name'),
          'id="scores-results-heading"'
        )
        expect(response.body).not_to match(%r{/scores/\d})
      end

      it 'opens the localized Smart Search query outside the scores frame without prefetching it' do
        get scores_path(locale: :de, q: 'Für Klavier')

        teaser = parsed(response.body).at_css('turbo-frame#scores a.smart-search-teaser-link')
        expect(teaser['href']).to eq(smart_search_path(locale: :de, q: 'Für Klavier'))
        expect(teaser['data-turbo-prefetch']).to eq('false')
        expect(teaser['data-turbo-frame']).to eq('_top')
      end

      it 'keeps the filter in the prev link — dropping it would flip page 2 back to the landing view' do
        25.times { |i| create(:score, title: "Piano Piece #{i}", instruments: 'Piano') }

        get scores_path(instrument: 'piano', page: 2)

        prev_href = parsed(response.body).at_css('a[rel="prev"]')&.[]('href')
        expect(prev_href).to eq('/scores?instrument=piano')
      end

      it 'points the Clear link at the bare landing URL when only filters survive (frame-missing net, server half)' do
        create(:score, title: 'Piano Prelude', instruments: 'Piano')

        get scores_path(instrument: 'piano')

        expect(response.body).to include('href="/scores"')
      end
    end
  end

  describe 'GET /scores/:id' do
    let(:browser_headers) do
      { 'HTTP_USER_AGENT' => 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/125.0 Safari/537.36' }
    end

    it 'counts browser views but not bots' do
      score = create(:score)
      expect { get score_path(id: score.id), headers: browser_headers }.to change { score.reload.views }.by(1)
      expect { get score_path(id: score.id), headers: { 'HTTP_USER_AGENT' => 'Googlebot/2.1 (+http://www.google.com/bot.html)' } }
        .not_to change { score.reload.views }
    end

    it 'serves HEAD and explicit prefetches without counting them, even for a normal browser' do
      score = create(:score)
      expect {
        head score_path(id: score.id), headers: browser_headers
        expect(response).to have_http_status(:ok)
        %w[Sec-Purpose Purpose X-Moz X-Sec-Purpose].each do |key|
          get score_path(id: score.id), headers: browser_headers.merge(key => 'prefetch')
          expect(response).to have_http_status(:ok)
        end
        get score_path(id: score.id), headers: browser_headers.merge('Sec-Purpose' => 'prefetch;prerender')
      }.not_to change { score.reload.views }
    end

    it 'excludes declared automation without blocking Linux, HeadlessChrome or a CUBOT phone' do
      score = create(:score)
      browser = browser_headers['HTTP_USER_AGENT']
      products = %w[Playwright/1.53 Claude-User/1.0 Perplexity-User/1.0 meta-externalagent/1.1]
      agents = ['python-requests/2.31.0', 'Mozilla/5.0 (compatible; Perplexity-User/1.0)']
      agents.concat(products.map { |product| "#{browser} #{product}" }).each do |agent|
        expect { get score_path(id: score.id), headers: { 'HTTP_USER_AGENT' => agent } }.not_to change { score.reload.views }
      end
      [browser.sub('Chrome', 'HeadlessChrome'), browser.sub('X11; Linux x86_64', 'Linux; Android 13; CUBOT X30')].each do |agent|
        expect { get score_path(id: score.id), headers: { 'HTTP_USER_AGENT' => agent, 'X-Moz' => 'other' } }.to change { score.reload.views }.by(1)
      end
    end

    it 'renders the persisted view count if SQLite is busy writing the increment' do
      score = create(:score, views: 7)
      expect(Score).to receive(:update_counters) { raise ActiveRecord::StatementTimeout, cause: SQLite3::BusyException.new }

      get score_path(id: score.id), headers: browser_headers

      expect(response).to have_http_status(:success)
      expect(Nokogiri::HTML(response.body).at_css('.score-stat-value').text).to eq('7')
      expect(score.reload.views).to eq(7)
    end

    it 'does not swallow an unrelated timeout writing the view count' do
      score = create(:score)
      allow(Score).to receive(:update_counters).and_raise(ActiveRecord::StatementTimeout)
      expect { get score_path(id: score.id), headers: browser_headers }.to raise_error(ActiveRecord::StatementTimeout)
    end

    it 'returns success with valid JSON-LD structured data' do
      score = create(:score, title: 'Test Piece', composer: 'Test Composer')
      get score_path(id: score.id)
      expect(response).to have_http_status(:success)

      json_ld_match = response.body.match(/<script type="application\/ld\+json">\s*(.+?)\s*<\/script>/m)
      json_ld = JSON.parse(json_ld_match[1])

      expect(json_ld['@type']).to eq('MusicComposition')
      expect(json_ld['name']).to eq('Test Piece')
      expect(json_ld['composer']['name']).to eq('Test Composer')
    end

    it 'includes SEO-critical metadata in JSON-LD' do
      score = create(:score,
        title: 'Sonata in C Major', composer: 'J.S. Bach',
        extraction_status: :extracted, duration_seconds: 180, page_count: 8, period: 'Baroque',
        genre: 'Sacred music-Choral music', voicing: 'SATB', instruments: 'A cappella'
      )
      get score_path(id: score.id)

      json_ld_match = response.body.match(/<script type="application\/ld\+json">\s*(.+?)\s*<\/script>/m)
      json_ld = JSON.parse(json_ld_match[1])

      expect(json_ld['timeRequired']).to eq('PT3M')
      expect(json_ld['numberOfPages']).to eq(8)
      expect(json_ld['genre']).to include('Sacred music', 'Baroque')
    end

    it 'returns 410 Gone for soft-deleted scores' do
      score = create(:score, title: 'Dead Piece', deleted_at: Time.current)

      get score_path(id: score.id)
      expect(response).to have_http_status(:gone)
    end

    it 'returns 404 for non-existent scores' do
      get score_path(id: 999_999_999)
      expect(response).to have_http_status(:not_found)
    end

    describe 'canonical link (near-dupe consolidation)' do
      def canonical_href(body)
        body[%r{<link rel="canonical" href="([^"]+)">}, 1]
      end

      let(:group_key) { 'crazy train|hl-123' }
      let!(:rep) do
        create(:score, :smd, title: 'Crazy Train - Full Score', group_key: group_key, is_group_representative: true)
      end
      let!(:member) do
        create(:score, :smd, title: 'Crazy Train - Trombone 2', group_key: group_key, is_group_representative: false)
      end

      it 'points a hidden member at the representative url (en), not at itself' do
        get score_path(id: member.id)

        href = canonical_href(response.body)
        expect(href).to end_with("/scores/#{rep.id}")
        expect(href).not_to include("/scores/#{member.id}")
      end

      it 'points a hidden member at the representative url in the same locale (de)' do
        get score_path(id: member.id, locale: 'de')

        href = canonical_href(response.body)
        expect(href).to end_with("/de/scores/#{rep.id}")
        expect(href).not_to include("/scores/#{member.id}")
      end

      it 'leaves the representative self-canonical' do
        get score_path(id: rep.id)

        expect(canonical_href(response.body)).to end_with("/scores/#{rep.id}")
      end

      it 'never noindexes a show page over a stray ?page, keeping the representative canonical' do
        get score_path(id: member.id, page: 2)

        expect(response.body).not_to include('name="robots"')
        expect(canonical_href(response.body)).to end_with("/scores/#{rep.id}")
      end

      it 'leaves a free score self-canonical' do
        free = create(:score, title: 'Locus Iste')

        get score_path(id: free.id)

        expect(canonical_href(response.body)).to end_with("/scores/#{free.id}")
      end

      it 'leaves an SMD ungrouped score self-canonical' do
        ungrouped = create(:score, :smd, title: 'Solo Product', group_key: nil)

        get score_path(id: ungrouped.id)

        expect(canonical_href(response.body)).to end_with("/scores/#{ungrouped.id}")
      end

      it 'suppresses self-hreflang on a canonicalized-away member but keeps it on the representative' do
        get score_path(id: member.id)
        expect(response.body).not_to include('hreflang')

        get score_path(id: rep.id)
        expect(response.body).to include('hreflang="en"')
      end
    end

    describe 'JSON-LD by source (Product vs MusicComposition)' do
      def json_ld(body)
        m = body.match(%r{<script type="application/ld\+json">\s*(.+?)\s*</script>}m)
        JSON.parse(m[1])
      end

      it 'quotes a priced SMD edition without inventing stock availability' do
        smd = create(:score, :smd, title: 'Crazy Train', price_usd: 79.49)

        get score_path(id: smd.id)
        data = json_ld(response.body)

        expect(data['@type']).to eq('Product')
        expect(data['offers']).to include('price' => '79.49', 'priceCurrency' => 'USD')
        expect(data['offers']).not_to have_key('availability')
        expect(data['image']).to eq(smd.preview_image_url)
        expect(data).not_to have_key('isAccessibleForFree')
        expect(data).not_to have_key('review')
        expect(data).not_to have_key('aggregateRating')
      end

      it 'keeps a free score as an accessible MusicComposition' do
        free = create(:score, title: 'Locus Iste', composer: 'Bruckner')

        get score_path(id: free.id)
        data = json_ld(response.body)

        expect(data['@type']).to eq('MusicComposition')
        expect(data['isAccessibleForFree']).to be true
        expect(data).not_to have_key('offers')
        expect(data).not_to have_key('encoding')
        expect(Nokogiri::HTML(response.body).at_css('meta[name="description"]')['content']).not_to include('PDF')
      end

      [nil, 0, -1].each do |price|
        it "keeps an SMD edition with price #{price.inspect} commercial and links to the partner without quoting a price" do
          smd = create(:score, :smd, title: 'No Price', price_usd: price, price_eur: 12.99)

          get score_path(id: smd.id)

          data = json_ld(response.body)
          expect(data['@type']).to eq('Product')
          expect(data).not_to have_key('isAccessibleForFree')
          expect(data).not_to have_key('offers')
          page = Nokogiri::HTML(response.body)
          expect(page.css('.dl-btn--buy').map { |link| link.text.strip }).to eq(['View on SMD'] * 2)
          expect(page.css('.score-fact-price')).to be_empty
        end
      end

      it 'does not promote a partner file path to a free download when the edition is delisted' do
        edition = create(:score, :stretta, :with_pdf, available_for_sale: false)
        get score_path(id: edition.id)

        data = json_ld(response.body)
        expect(data['@type']).to eq('Product')
        expect(data).not_to have_key('encoding')
        expect(data).not_to have_key('license')
        expect(Nokogiri::HTML(response.body).css('.dl-btn, a[href*="/file/"]')).to be_empty
      end
    end

    describe 'Phase 2a CTR lifts (buy-intent title, priced CTA, breadcrumbs)' do
      def breadcrumb_json_ld(body)
        script = body.scan(%r{<script type="application/ld\+json">\s*(.+?)\s*</script>}m)
                     .map { |m| JSON.parse(m[0]) }
                     .find { |d| d['@type'] == 'BreadcrumbList' }
        script
      end

      it 'gives an SMD category score a buy-intent title, priced CTA, and a breadcrumb' do
        smd = create(:score, :smd, title: 'Crazy Train', smd_category: 'Jazz Ensemble', price_usd: 64.79)

        get score_path(id: smd.id)

        expect(response.body).to include('<title>Crazy Train for Jazz Ensemble — Sheet Music | ScoreBase</title>')
        expect(response.body).to include('Buy on SMD — $64.79')

        crumbs = breadcrumb_json_ld(response.body)
        expect(crumbs).to be_present
        # Positions sequential (hub crumb present only if the hub meets threshold,
        # which it won't in a fresh test DB — so 2 or 3 items, always ending at the score)
        positions = crumbs['itemListElement'].map { |i| i['position'] }
        expect(positions).to eq((1..positions.size).to_a)
        expect(crumbs['itemListElement'].last['name']).to eq('Crazy Train')
      end

      it 'wires the SMD buy button to the client-side click-tracking hook' do
        smd = create(:score, :smd, title: 'Crazy Train', price_usd: 64.79)

        get score_path(id: smd.id)

        expect(response.body).to include(%(data-buy-redirect-score-id-value="#{smd.id}"))
        expect(response.body).to include(%(data-buy-redirect-event-value="SMD click"))
        buttons = Nokogiri::HTML(response.body).css('[data-controller="buy-redirect"]')
        expect(buttons.map { |node| node['data-buy-redirect-placement-value'] }).to match_array(%w[mobile sidebar])
        expect(buttons.map { |node| node['data-buy-redirect-page-score-id-value'] }).to all(eq(smd.id.to_s))
      end

      it 'includes the SMD category in the meta description' do
        smd = create(:score, :smd, title: 'Fanfare', smd_category: 'Concert Band', instruments: 'Trumpet')

        get score_path(id: smd.id)

        expect(response.body).to match(/<meta name="description"[^>]*Concert Band/)
      end

      it 'leaves a free score title plain and its buy area unchanged' do
        free = create(:score, :pdmx, title: 'Test Piece', composer: 'Test Composer')

        get score_path(id: free.id)

        expect(response.body).to include('<title>Test Piece - Test Composer | ScoreBase</title>')
        expect(response.body).to include('Download PDF') # the free download button really renders
        expect(response.body).not_to include('Buy on SMD')
        expect(response.body).not_to include('View on SMD')
      end

      it 'appends the catalog number to the title, h1 and meta description of an IMSLP score' do
        score = create(:score, :imslp, title: 'Magnificat Fugue', composer: 'Pachelbel', catalog_number: 'P.257')

        get score_path(id: score.id)

        expect(response.body).to include('<title>Magnificat Fugue, P.257 - Pachelbel | ScoreBase</title>')
        expect(response.body).to include('Magnificat Fugue, P.257</h1>')
        expect(response.body).to match(/<meta name="description"[^>]*Magnificat Fugue, P\.257 by Pachelbel/)
      end

      it 'renders the German priced CTA on the /de SMD page' do
        smd = create(:score, :smd, title: 'Crazy Train', composer: 'Test', smd_category: 'Jazz Ensemble', price_usd: 64.79)

        get score_path(id: smd.id, locale: 'de')

        expect(response.body).to include('Bei SMD kaufen — $64.79')
        page = Nokogiri::HTML(response.body)
        expect(page.at_css('title').text).to eq('Crazy Train für Jazz Ensemble — Noten | ScoreBase')
        expect(page.at_css('meta[name="description"]')['content']).to eq('Crazy Train von Test — Jazz Ensemble — Bei Sheet Music Direct ansehen.')
      end
    end

    describe 'ensemble hub link' do
      it 'links an SMD score to the hub for its ensemble category' do
        create_list(:score, HubDataBuilder::THRESHOLD, :smd, smd_category: 'Concert Band')
        score = create(:score, :smd, smd_category: 'Concert Band')

        get score_path(id: score.id)

        expect(response.body).to include("href=\"#{ensemble_path(slug: 'concert-band')}\"")
      end
    end

    describe 'professional editions cross-links' do
      let(:free) { create(:score, title: 'Locus Iste', composer: 'Bruckner, Anton') }
      let(:edition) { create(:score, :smd, title: 'Locus Iste', composer: 'Anton Bruckner') }

      it 'renders the section linking to the matched edition' do
        ScoreSmdMatch.create!(score: free, smd_score: edition, rank: 1)

        get score_path(id: free.id)

        expect(response.body).to include('Professional Editions')
        expect(response.body).to include(score_path(id: edition.id))
      end

      it 'tracks the free page separately from each edition bought on it' do
        second = create(:score, :smd, title: 'Locus Iste', composer: 'Anton Bruckner')
        ScoreSmdMatch.create!(score: free, smd_score: edition, rank: 1)
        ScoreSmdMatch.create!(score: free, smd_score: second, rank: 2)

        get score_path(id: free.id)

        buttons = Nokogiri::HTML(response.body).css('[data-controller="buy-redirect"]')
        expect(buttons.map { |node| node['data-buy-redirect-page-score-id-value'] }).to eq([ free.id.to_s ] * 2)
        expect(buttons.map { |node| node['data-buy-redirect-score-id-value'] }).to eq([ edition.id.to_s, second.id.to_s ])
        expect(buttons.map { |node| node['data-buy-redirect-placement-value'] }).to eq(%w[edition_hero edition_list])
      end

      it 'omits the section without matches' do
        get score_path(id: free.id)

        expect(response.body).not_to include('Professional Editions')
      end

      it 'omits the section on SMD score pages even when match rows point at them' do
        other = create(:score, :smd, title: 'Locus Iste - Full Score')
        ScoreSmdMatch.create!(score: edition, smd_score: other, rank: 1)

        get score_path(id: edition.id)

        expect(response.body).not_to include('Professional Editions')
      end

      it 'never creates an Ahoy visit server-side' do
        expect {
          get score_path(id: edition.id), headers: browser_headers
        }.not_to change { Ahoy::Visit.count }
      end

      it 'skips the view counter on Turbo hover-prefetch requests' do
        expect {
          get score_path(id: edition.id),
              headers: browser_headers.merge('HTTP_X_SEC_PURPOSE' => 'prefetch')
        }.not_to change { edition.reload.views }
      end
    end

    describe 'gallery preview image' do
      it 'renders the stored thumbnail attachment when thumbnail_url is absent (CPDL/OpenScore)' do
        # Real attachment so has_thumbnail? is genuinely true; stub only the URL (Disk service
        # can't generate one in test). object-contain is unique to the gallery image branch.
        allow_any_instance_of(Score).to receive(:thumbnail).and_return('https://cdn.test/preview.webp')
        score = create(:score, :cpdl, thumbnail_url: nil)
        score.thumbnail_image.attach(io: StringIO.new('x'), filename: 't.webp', content_type: 'image/webp')

        get score_path(id: score.id)

        expect(response).to have_http_status(:success)
        expect(response.body).to include('object-contain')
      end
    end

    describe 'language switcher' do
      it 'links to the unprefixed English URL on a German page, not a /en/ redirect' do
        score = create(:score, title: 'Test Piece')

        get score_path(id: score.id, locale: 'de')

        expect(response).to have_http_status(:success)
        expect(response.body).not_to include("/en/scores/#{score.id}")
      end
    end
  end
end
