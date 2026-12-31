class SavedScoresController < ApplicationController
  def index
  end

  # Resolve a browser-owned selection without putting its contents in URLs or visits.
  def editions
    no_store
    ids = params[:saved_ids]
    return head :bad_request unless ids.is_a?(Array) && ids.size.between?(1, 100) &&
      ids.all? { |id| id.is_a?(Integer) && id.between?(1, 2**53 - 1) }

    @scores = Score.active.with_attached_thumbnail_image.where(id: ids).index_by(&:id)
    @ids = ids.uniq
    @partners = Stretta::FormatPartner.alternatives(@scores.values)
    @preview = params[:preview] == true
    render partial: "editions", formats: :html, content_type: "text/html"
  end
end
