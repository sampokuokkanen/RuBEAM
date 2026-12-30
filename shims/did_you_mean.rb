# did_you_mean for RuBEAM: the spell checkers. It doesn't add to errors' messages, as it does in
# CRuby: names are known when a program is compiled.
module DidYouMean
  def self.correct_error(_class, _checker) = nil
  def self.spell_checkers = {}
end
require "did_you_mean/spell_checker"
