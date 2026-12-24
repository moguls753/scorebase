# frozen_string_literal: true

# Which partner editions a free score should offer (docs/stretta-import-plan.md §13).
#
# Never two buy boxes for the same work. Compare purchasable editions first,
# then instrumentation, using the reader's locale only to break ties.
class PartnerEditions
  Result = Data.define(:smd, :stretta)

  def self.for(score) = new(score).call

  def initialize(score)
    @score = score
  end

  def call
    smd = @score.professional_editions.with_attached_thumbnail_image.to_a
    stretta = @score.stretta_editions.with_attached_thumbnail_image.to_a
    return Result.new(smd: smd, stretta: stretta) if smd.empty? || stretta.empty?

    resolve(smd, stretta)
  end

  private

  def resolve(smd, stretta)
    smd_by_title = by_title(smd)
    by_title(stretta).each do |title, stretta_editions|
      smd_editions = smd_by_title[title]
      next unless smd_editions

      if stretta_wins?(stretta_editions, smd_editions)
        smd -= smd_editions
      else
        stretta -= stretta_editions
      end
    end

    Result.new(smd: smd, stretta: stretta)
  end

  def by_title(editions)
    editions.group_by { |edition| MusicText.normalize(edition.title) }
  end

  def stretta_wins?(stretta, smd)
    available_stretta = stretta.select(&:recommendable_purchase_target?)
    available_smd = smd.select(&:recommendable_purchase_target?)
    return true if available_stretta.any? && available_smd.empty?
    return false if available_smd.any? && available_stretta.empty?

    stretta_fits = (available_stretta.presence || stretta).any? { |edition| fits?(SmdMatchFinder.instrument_family(edition.instruments)) }
    smd_fits = (available_smd.presence || smd).any? { |edition| fits?(SmdMatchFinder.smd_family(edition.main_instrument)) }
    return stretta_fits if stretta_fits != smd_fits

    german_locale?
  end

  def german_locale?
    I18n.locale == :de
  end

  def fits?(family)
    SmdMatchFinder.compatible?(free_family, family)
  end

  def free_family
    @free_family ||= SmdMatchFinder.free_family(@score.voicing, @score.has_vocal, @score.instruments)
  end
end
