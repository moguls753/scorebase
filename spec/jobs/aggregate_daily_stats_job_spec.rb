require 'rails_helper'

RSpec.describe AggregateDailyStatsJob, type: :job do
  def make_visit(at, referring_domain: nil)
    Ahoy::Visit.create!(
      started_at: at,
      referring_domain: referring_domain,
      visit_token: SecureRandom.uuid,
      visitor_token: SecureRandom.uuid
    )
  end

  def add_pageview(visit, at)
    Ahoy::Event.create!(visit: visit, name: "$view", properties: { "page" => "/" }, time: at)
  end

  describe '#perform' do
    let(:midnight) { Time.utc(2026, 11, 10) }

    it 'aggregates today and yesterday immediately when there are views, even at UTC midnight' do
      travel_to(midnight)
      today_visit     = make_visit(Time.current)
      yesterday_visit = make_visit(1.day.ago)
      add_pageview(today_visit,     Time.current)
      add_pageview(yesterday_visit, 1.day.ago)

      described_class.new.perform

      expect(DailyStat.find_by(date: Date.current)&.visits).to eq(1)
      expect(DailyStat.find_by(date: Date.current - 1)&.visits).to eq(1)
    end

    it 'defers starts without views only on the current day until 00:01 UTC' do
      make_visit(midnight - 1.second)
      make_visit(midnight)

      [midnight, midnight + 59.seconds].each do |time|
        travel_to(time)
        described_class.new.perform
        expect(DailyStat.pluck(:date, :visits)).to eq([[midnight.to_date.yesterday, 1]])
      end

      travel_to(midnight + 1.minute)
      described_class.new.perform
      expect(DailyStat.find_by!(date: midnight.to_date)).to have_attributes(visits: 1, human_visits: 0)
    end

    context 'when the job runs between a midnight click and a delayed view' do
      before do
        travel_to(midnight + 2.seconds)
        visit = make_visit(midnight)
        Ahoy::Event.create!(visit: visit, name: 'SMD click', properties: { score_id: 7 }, time: midnight)
        described_class.new.perform

        # Simulate the delayed view moving the visit start back across UTC midnight.
        visit.update!(started_at: midnight - 1.second, referring_domain: 'example.org')
        add_pageview(visit, visit.started_at)
      end

      it 'does not leave an extra start or measured day when only the click remains' do
        travel_to(midnight + 1.hour)
        described_class.new.perform

        summary = DailyStat.summary
        expect(summary).to include(days: 1, visits: 1, human_visits: 1, human_share: 100.0, avg_human: 1.0)
        expect(DailyStat.sole.date).to eq(midnight.to_date.yesterday)
        expect(summary.dig(:partners, 'smd', :clicks)).to eq(0)
      end

      it 'counts a later visit and only its own click on the new day' do
        travel_to(midnight + 12.hours)
        later = make_visit(Time.current, referring_domain: 'example.org')
        add_pageview(later, Time.current)
        Ahoy::Event.create!(visit: later, name: 'SMD click', properties: { score_id: 8 }, time: Time.current)

        travel_to(midnight + 13.hours)
        described_class.new.perform

        expect(DailyStat.summary).to include(days: 2, visits: 2, human_visits: 2, human_share: 100.0)
        expect(DailyStat.find_by!(date: midnight.to_date).smd_clicks_by_score).to eq('8' => 1)
      end
    end

    it 'preserves a completed day with only a click from a previous visit' do
      travel_to(midnight + 1.day)
      row = create(:daily_stat, date: midnight.to_date, visits: 7, human_visits: 3)
      visit = make_visit(midnight - 1.second)
      Ahoy::Event.create!(visit: visit, name: 'SMD click', properties: { score_id: 7 }, time: midnight)

      expect { described_class.new.perform }.not_to change { row.reload.attributes }
    end

    it 'keeps only the current and previous 28 UTC days of list statistics, without pruning the visits' do
      travel_to(midnight)
      [29, 28, 1, 0].each do |age|
        date = Date.current - age
        SavedListAction.increment_for(date, "open")
        SavedScoreAdd.increment_for(date, 7)
        SavedScoreVisit.mark(date, make_visit(date.noon).id)
      end

      2.times { described_class.new.perform }
      [SavedListAction, SavedScoreAdd, SavedScoreVisit].each do |model|
        expect(model.pluck(:date)).to contain_exactly(Date.current - 28, Date.yesterday, Date.current)
      end
      expect(Ahoy::Visit.count).to eq(4)
    end

    it 'prunes Ahoy data older than the retention window' do
      old_visit     = make_visit(220.days.ago)
      recent_visit  = make_visit(100.days.ago)
      add_pageview(old_visit,    220.days.ago)
      add_pageview(recent_visit, 100.days.ago)

      expect { described_class.new.perform }
        .to change { Ahoy::Visit.count }.from(2).to(1)
        .and change { Ahoy::Event.count }.from(2).to(1)

      expect(Ahoy::Visit.exists?(recent_visit.id)).to be true
      expect(Ahoy::Event.where(time: 100.days.ago.beginning_of_day..100.days.ago.end_of_day).count).to eq(1)
    end
  end
end
