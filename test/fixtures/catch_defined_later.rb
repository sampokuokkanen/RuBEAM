# A `catch` that a class gets as the program runs is the one it calls
class C
  def go = catch(:tag) { :builtin }
end
C.class_eval("def catch(tag); :custom; end" + ARGV.first.to_s)
p C.new.go
