# frozen_string_literal: true

FactoryBot.define do
  factory :smd_choral_score, parent: :score, traits: [:smd] do
    title { "Lumière du matin (arr. Ada West)" }
    composer { "North, Mira" }
    artist { "Mira North" }
    contributors { ["Mira North", "Ada West"] }
    brand { "North Press" }
    smd_category { "SATB Choir" }
    main_instrument { "Choir" }
    arrangement_category { "Choir" }
    instruments { "Choir, Choral, Voice" }
    page_count { 11 }
  end
end
