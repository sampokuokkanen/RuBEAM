# `send :include, X` is `include X`
module Loud
  def say = "#{word}!"
end
module Made
  def made = new
end
module First
  def word = "first #{super}"
end
class Speaker
  send :include, Loud
  send :extend, Made
  __send__(:prepend, First)
  def word = "hi"
end
p Speaker.made.say, Speaker.include?(Loud)
