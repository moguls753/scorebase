class PagesController < ApplicationController
  def about
  end

  def impressum
  end

  def pro
    # Pro landing page with waitlist form
    # Waitlist implementation: see WaitlistSignupsController and WaitlistMailer
    @total_count = Score.catalogue_count
  end
end
