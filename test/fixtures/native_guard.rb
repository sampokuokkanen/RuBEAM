begin
  __native__(:File, :rm_rf, "/")
rescue NameError => e
  puts e.class
end
begin
  __native__(:XML, :no_such_function_here)
rescue NoMethodError => e
  puts e.class
end
