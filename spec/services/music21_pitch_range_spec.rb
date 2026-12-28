# frozen_string_literal: true

require "rails_helper"

RSpec.describe Music21PitchRange do
  describe ".parse" do
    it "reads music21 dashes as flats and preserves enharmonic spelling across octaves" do
      pitches = described_class.parse("E-4", "E-5")
      expect(pitches.map(&:midi)).to eq([63, 75])
      expect(pitches.map(&:scientific)).to eq(["Eb4", "Eb5"])
      expect(pitches.map(&:helmholtz)).to eq(["es'", "es''"])

      expect(described_class.parse("Eb4", "D#5").map(&:midi)).to eq([63, 75])
      expect(described_class.parse("B#3", "C4", semitones: 0).map(&:scientific)).to eq(["B#3", "C4"])
      expect(described_class.parse("B-3", "B3").map(&:helmholtz)).to eq(["b", "h"])
      expect(described_class.parse("Ab2", "F#4").map(&:helmholtz)).to eq(["As", "fis'"])
    end

    it "keeps the notated octave even when a flat crosses a C boundary" do
      pitches = described_class.parse("C-0", "C8")
      expect(pitches.map(&:midi)).to eq([11, 108])
      expect(pitches.map(&:helmholtz)).to eq(["Ces,,", "c'''''"])
    end

    it "recognizes doubled accidentals without collapsing them to singles" do
      pitches = described_class.parse("B--3", "F##4")
      expect(pitches.map(&:midi)).to eq([57, 67])
      expect(pitches.map(&:scientific)).to eq(["Bbb3", "F##4"])
      expect(pitches.map(&:helmholtz)).to eq(["heses", "fisis'"])
    end

    it "disambiguates real negative octaves only with a unique, consistent reading" do
      expect(described_class.parse("C-1", "G9", semitones: 127).map(&:midi)).to eq([0, 127])
      expect(described_class.parse("C-1", "G9", semitones: 104).map(&:midi)).to eq([23, 127])
      expect(described_class.parse("F#-1", "B--1", semitones: 4).map(&:midi)).to eq([6, 10])
      expect(described_class.parse("C-1", "G9")).to be_nil
      expect(described_class.parse("C-1", "B-1", semitones: 11)).to be_nil
      expect(described_class.parse("G-2", "C4", semitones: 65)).to be_nil
    end

    it "does not infer octave -1 when a triple flat also fits", :aggregate_failures do
      expect(described_class.parse("D---1", "E---1", semitones: 2)).to be_nil
      expect(described_class.parse("D---1", "E---1")).to be_nil
      expect(described_class.parse("D---1", "E--1", semitones: 3)).to be_nil
      expect(described_class.parse("D---1", "C4")).to be_nil
    end

    it "displays a uniquely measured double flat in octave -1 but not a triple flat" do
      expect(described_class.parse("D---1", "C4", semitones: 60).map(&:midi)).to eq([0, 60])
      expect(described_class.parse("D---1", "C4", semitones: 37)).to be_nil
    end

    it "rejects malformed, unsupported and out-of-MIDI pitches" do
      [nil, 60, [], "", "H4", "C", "C4\nD4", "C-10", "C#b4", "G~5", "G#9", "C#-2", "C100", "D---4", "E----1"].each do |pitch|
        expect(described_class.parse(pitch, pitch)).to be_nil, pitch.inspect
      end
    end

    it "rejects reversed bounds and conflicting measurements, including zero" do
      expect(described_class.parse("C4", "C-4")).to be_nil
      expect(described_class.parse("D4", "E-4", semitones: 0)).to be_nil
      expect(described_class.parse("C4", "G4", semitones: 8)).to be_nil
      expect(described_class.parse("B3", "C4", semitones: "1")).to be_nil
    end
  end
end
