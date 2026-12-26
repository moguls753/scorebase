# frozen_string_literal: true

require "rails_helper"

RSpec.describe ApplicationHelper, type: :helper do
  describe "#language_switch_path" do
    it "drops the whole language filter if any part is nested or blank" do
      allow(helper).to receive(:controller_name).and_return("scores")
      allow(helper).to receive(:action_name).and_return("index")
      ["language[token]=private", "language[]=German&language[][token]=private",
       "language[]=German&language[][]=Latin", "language[]=German&language[]=+"].each do |filter|
        request = ActionDispatch::Request.new(Rack::MockRequest.env_for("/scores?q=Prelude&#{filter}"))
        allow(helper).to receive(:request).and_return(request)
        expect(helper.language_switch_path(:de)).to eq("/de/scores?q=Prelude")
      end
    end
  end
end
