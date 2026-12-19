# frozen_string_literal: true

require "rails_helper"
require "rake"

RSpec.describe "rag tasks" do
  around do |example|
    Rake.with_application do
      Rake::Task.define_task(:environment)
      load Rails.root.join("lib/tasks/rag.rake")
      example.run
    end
  end

  it "rejects SOURCE instead of silently generating for other sources" do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with("SOURCE").and_return("stretta")
    expect(GenerateSearchTextJob).not_to receive(:perform_now)
    expect { Rake::Task["rag:generate"].invoke }.to raise_error(SystemExit).and output.to_stderr
  end

  it "reports freshness for the selected active catalogue without blessing legacy texts" do
    current = create(:score, search_text: "Generated")
    current.update!(search_text_fingerprint: SearchTextGenerator.new.fingerprint(current))
    legacy = create(:score, search_text: "Legacy")
    create(:score, search_text: "Old", search_text_fingerprint: "stale")
    create(:score, deleted_at: Time.current)
    create(:score, :stretta)
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with("SOURCE").and_return("pdmx")

    counts = a_string_including("current: 1", "unknown: 1", "stale: 1", "absent: 0")
    expect { Rake::Task["rag:check_search_text"].invoke }.to output(counts).to_stdout
    expect(legacy.reload.search_text_fingerprint).to be_nil
  end

  it "clears fingerprints along with the texts on general and SMD resets" do
    attributes = { search_text: "Old", search_text_fingerprint: "old" }
    failed = create(:score, **attributes, rag_status: :failed)
    smd = create(:score, :smd, **attributes, rag_status: :indexed)
    allow(ENV).to receive(:fetch).and_call_original
    allow(ENV).to receive(:fetch).with("SCOPE", "failed").and_return("failed")

    expect { Rake::Task["rag:reset"].invoke }.to output.to_stdout
    expect(smd.reload.search_text_fingerprint).to eq("old")
    expect { Rake::Task["rag:reset_smd"].invoke }.to output.to_stdout
    [failed, smd].each { |score| expect(score.reload).to have_attributes(search_text: nil, search_text_fingerprint: nil) }
  end
end
