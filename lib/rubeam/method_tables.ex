defmodule RuBEAM.MethodTables do
  @moduledoc """
  Instance method names of the builtin classes, for respond_to? on builtin
  values. Generated from CRuby 4.1.0 (`tool/method_tables.rb`).
  """

  @enumerable MapSet.new(~w(all? any? chain chunk chunk_while collect collect_concat compact count cycle detect drop drop_while each_cons each_entry each_slice each_with_index each_with_object entries filter filter_map find find_all find_index first flat_map grep grep_v group_by include? inject lazy map max max_by member? min min_by minmax minmax_by none? one? partition reduce reject reverse_each select slice_after slice_before slice_when sort sort_by sum take take_while tally to_a to_h to_set uniq zip))
  @array MapSet.new(~w(! != !~ & * + - << <=> == === [] []= __id__ __send__ all? any? append assoc at bsearch bsearch_index chain chunk chunk_while class clear clone collect collect! collect_concat combination compact compact! concat count cycle deconstruct define_singleton_method delete delete_at delete_if detect difference dig display drop drop_while dup each each_cons each_entry each_index each_slice each_with_index each_with_object empty? entries enum_for eql? equal? extend fetch fetch_values fill filter filter! filter_map find find_all find_index first flat_map flatten flatten! freeze frozen? grep grep_v group_by hash include? index inject insert inspect instance_eval instance_exec instance_of? instance_variable_defined? instance_variable_get instance_variable_set instance_variables intersect? intersection is_a? itself join keep_if kind_of? last lazy length map map! max max_by member? method methods min min_by minmax minmax_by nil? none? object_id one? pack partition permutation pop prepend private_methods product protected_methods public_method public_methods public_send push rassoc reduce reject reject! remove_instance_variable repeated_combination repeated_permutation replace respond_to? reverse reverse! reverse_each rfind rindex rotate rotate! sample select select! send shift shuffle shuffle! singleton_class singleton_method singleton_methods size slice slice! slice_after slice_before slice_when sort sort! sort_by sort_by! sum take take_while tally tap then to_a to_ary to_enum to_h to_s to_set transpose union uniq uniq! unshift values_at yield_self zip |))
  @hash MapSet.new(~w(! != !~ < <= <=> == === > >= [] []= __id__ __send__ all? any? assoc chain chunk chunk_while class clear clone collect collect_concat compact compact! compare_by_identity compare_by_identity? count cycle deconstruct_keys default default= default_proc default_proc= define_singleton_method delete delete_if detect dig display drop drop_while dup each each_cons each_entry each_key each_pair each_slice each_value each_with_index each_with_object empty? entries enum_for eql? equal? except extend fetch fetch_values filter filter! filter_map find find_all find_index first flat_map flatten freeze frozen? grep grep_v group_by has_key? has_value? hash include? inject inspect instance_eval instance_exec instance_of? instance_variable_defined? instance_variable_get instance_variable_set instance_variables invert is_a? itself keep_if key key? keys kind_of? lazy length map max max_by member? merge merge! method methods min min_by minmax minmax_by nil? none? object_id one? partition private_methods protected_methods public_method public_methods public_send rassoc reduce rehash reject reject! remove_instance_variable replace respond_to? reverse_each select select! send shift singleton_class singleton_method singleton_methods size slice slice_after slice_before slice_when sort sort_by store sum take take_while tally tap then to_a to_enum to_h to_hash to_proc to_s to_set transform_keys transform_keys! transform_values transform_values! uniq update value? values values_at yield_self zip))
  @string MapSet.new(~w(! != !~ % * + +@ -@ < << <= <=> == === =~ > >= [] []= __id__ __send__ append_as_bytes ascii_only? b between? bit_clear bit_count bit_flip bit_get bit_index bit_put bit_set bit_set? bitwise_and bitwise_and! bitwise_not bitwise_not! bitwise_or bitwise_or! bitwise_xor bitwise_xor! byteindex byterindex bytes bytesize byteslice bytesplice capitalize capitalize! casecmp casecmp? center chars chomp chomp! chop chop! chr clamp class clear clone codepoints concat count crypt dedup define_singleton_method delete delete! delete_prefix delete_prefix! delete_suffix delete_suffix! display downcase downcase! dump dup each_byte each_char each_codepoint each_grapheme_cluster each_line empty? encode encode! encoding end_with? enum_for eql? equal? extend force_encoding freeze frozen? getbyte grapheme_clusters gsub gsub! hash hex include? index insert inspect instance_eval instance_exec instance_of? instance_variable_defined? instance_variable_get instance_variable_set instance_variables intern is_a? itself kind_of? length lines ljust lstrip lstrip! match match? method methods next next! nil? object_id oct ord partition prepend private_methods protected_methods public_method public_methods public_send remove_instance_variable replace respond_to? reverse reverse! rindex rjust rpartition rstrip rstrip! scan scrub scrub! send setbyte singleton_class singleton_method singleton_methods size slice slice! split squeeze squeeze! start_with? strip strip! sub sub! succ succ! sum swapcase swapcase! tap then to_c to_enum to_f to_i to_r to_s to_str to_sym tr tr! tr_s tr_s! undump unicode_normalize unicode_normalize! unicode_normalized? unpack unpack1 upcase upcase! upto valid_encoding? yield_self))
  @integer MapSet.new(~w(! != !~ % & * ** + +@ - -@ / < << <= <=> == === > >= >> [] ^ __id__ __send__ abs abs2 allbits? angle anybits? arg between? bit_count bit_length ceil ceildiv chr clamp class clone coerce conj conjugate define_singleton_method denominator digits display div divmod downto dup enum_for eql? equal? even? extend fdiv finite? floor freeze frozen? gcd gcdlcm hash i imag imaginary infinite? inspect instance_eval instance_exec instance_of? instance_variable_defined? instance_variable_get instance_variable_set instance_variables integer? is_a? itself kind_of? lcm magnitude method methods modulo negative? next nil? nobits? nonzero? numerator object_id odd? ord phase polar positive? pow pred private_methods protected_methods public_method public_methods public_send quo rationalize real real? rect rectangular remainder remove_instance_variable respond_to? round send singleton_class singleton_method singleton_method_added singleton_methods size step succ tap then times to_c to_enum to_f to_i to_int to_r to_s truncate upto yield_self zero? | ~))
  @float MapSet.new(~w(! != !~ % * ** + +@ - -@ / < <= <=> == === > >= __id__ __send__ abs abs2 angle arg between? ceil clamp class clone coerce conj conjugate define_singleton_method denominator display div divmod dup enum_for eql? equal? extend fdiv finite? floor freeze frozen? hash i imag imaginary infinite? inspect instance_eval instance_exec instance_of? instance_variable_defined? instance_variable_get instance_variable_set instance_variables integer? is_a? itself kind_of? magnitude method methods modulo nan? negative? next_float nil? nonzero? numerator object_id phase polar positive? prev_float private_methods protected_methods public_method public_methods public_send quo rationalize real real? rect rectangular remainder remove_instance_variable respond_to? round send singleton_class singleton_method singleton_method_added singleton_methods step tap then to_c to_enum to_f to_i to_int to_r to_s truncate yield_self zero?))
  @symbol MapSet.new(~w(! != !~ < <= <=> == === =~ > >= [] __id__ __send__ between? capitalize casecmp casecmp? clamp class clone define_singleton_method display downcase dup empty? encoding end_with? enum_for eql? equal? extend freeze frozen? hash id2name inspect instance_eval instance_exec instance_of? instance_variable_defined? instance_variable_get instance_variable_set instance_variables intern is_a? itself kind_of? length match match? method methods name next nil? object_id private_methods protected_methods public_method public_methods public_send remove_instance_variable respond_to? send singleton_class singleton_method singleton_methods size slice start_with? succ swapcase tap then to_enum to_proc to_s to_sym upcase yield_self))
  @range MapSet.new(~w(! != !~ % <=> == === __id__ __send__ all? any? begin bsearch chain chunk chunk_while clamp class clone collect collect_concat compact count cover? cycle define_singleton_method detect display drop drop_while dup each each_cons each_entry each_slice each_with_index each_with_object end entries enum_for eql? equal? exclude_end? extend filter filter_map find find_all find_index first flat_map freeze frozen? grep grep_v group_by hash include? inject inspect instance_eval instance_exec instance_of? instance_variable_defined? instance_variable_get instance_variable_set instance_variables is_a? itself kind_of? last lazy map max max_by member? method methods min min_by minmax minmax_by nil? none? object_id one? overlap? partition private_methods protected_methods public_method public_methods public_send reduce reject remove_instance_variable respond_to? reverse_each select send singleton_class singleton_method singleton_methods size slice_after slice_before slice_when sort sort_by step sum take take_while tally tap then to_a to_enum to_h to_s to_set uniq yield_self zip))
  @nilclass MapSet.new(~w(! != !~ & <=> == === =~ ^ __id__ __send__ class clone define_singleton_method display dup enum_for eql? equal? extend freeze frozen? hash inspect instance_eval instance_exec instance_of? instance_variable_defined? instance_variable_get instance_variable_set instance_variables is_a? itself kind_of? method methods nil? object_id private_methods protected_methods public_method public_methods public_send rationalize remove_instance_variable respond_to? send singleton_class singleton_method singleton_methods tap then to_a to_c to_enum to_f to_h to_i to_r to_s yield_self |))
  @trueclass MapSet.new(~w(! != !~ & <=> == === ^ __id__ __send__ class clone define_singleton_method display dup enum_for eql? equal? extend freeze frozen? hash inspect instance_eval instance_exec instance_of? instance_variable_defined? instance_variable_get instance_variable_set instance_variables is_a? itself kind_of? method methods nil? object_id private_methods protected_methods public_method public_methods public_send remove_instance_variable respond_to? send singleton_class singleton_method singleton_methods tap then to_enum to_s yield_self |))
  @falseclass MapSet.new(~w(! != !~ & <=> == === ^ __id__ __send__ class clone define_singleton_method display dup enum_for eql? equal? extend freeze frozen? hash inspect instance_eval instance_exec instance_of? instance_variable_defined? instance_variable_get instance_variable_set instance_variables is_a? itself kind_of? method methods nil? object_id private_methods protected_methods public_method public_methods public_send remove_instance_variable respond_to? send singleton_class singleton_method singleton_methods tap then to_enum to_s yield_self |))
  @proc MapSet.new(~w(! != !~ << <=> == === >> [] __id__ __send__ arity binding call class clone curry define_singleton_method display dup enum_for eql? equal? extend freeze frozen? hash inspect instance_eval instance_exec instance_of? instance_variable_defined? instance_variable_get instance_variable_set instance_variables is_a? itself kind_of? lambda? method methods nil? object_id parameters private_methods protected_methods public_method public_methods public_send refined remove_instance_variable respond_to? ruby2_keywords send singleton_class singleton_method singleton_methods source_location source_range syntax_tree tap then to_enum to_proc to_s yield yield_self))
  @regexp MapSet.new(~w(! != !~ <=> == === =~ __id__ __send__ casefold? class clone define_singleton_method display dup encoding enum_for eql? equal? extend fixed_encoding? freeze frozen? hash inspect instance_eval instance_exec instance_of? instance_variable_defined? instance_variable_get instance_variable_set instance_variables is_a? itself kind_of? match match? method methods named_captures names nil? object_id options private_methods protected_methods public_method public_methods public_send remove_instance_variable respond_to? send singleton_class singleton_method singleton_methods source tap then timeout to_enum to_s yield_self ~))
  @matchdata MapSet.new(~w(! != !~ <=> == === [] __id__ __send__ begin bytebegin byteend byteoffset captures class clone deconstruct deconstruct_keys define_singleton_method display dup end enum_for eql? equal? extend freeze frozen? hash inspect instance_eval instance_exec instance_of? instance_variable_defined? instance_variable_get instance_variable_set instance_variables integer_at is_a? itself kind_of? length match match_length method methods named_captures names nil? object_id offset post_match pre_match private_methods protected_methods public_method public_methods public_send regexp remove_instance_variable respond_to? send singleton_class singleton_method singleton_methods size string tap then to_a to_enum to_s values_at yield_self))
  @encoding MapSet.new(~w(! != !~ <=> == === __id__ __send__ _dump ascii_compatible? class clone define_singleton_method display dummy? dup enum_for eql? equal? extend freeze frozen? hash inspect instance_eval instance_exec instance_of? instance_variable_defined? instance_variable_get instance_variable_set instance_variables is_a? itself kind_of? method methods name names nil? object_id private_methods protected_methods public_method public_methods public_send remove_instance_variable respond_to? send singleton_class singleton_method singleton_methods tap then to_enum to_s yield_self))
  @method MapSet.new(~w(! != !~ << <=> == === >> [] __id__ __send__ arity box call class clone curry define_singleton_method display dup enum_for eql? equal? extend freeze frozen? hash inspect instance_eval instance_exec instance_of? instance_variable_defined? instance_variable_get instance_variable_set instance_variables is_a? itself kind_of? method methods name nil? object_id original_name owner parameters private_methods protected_methods public_method public_methods public_send receiver remove_instance_variable respond_to? send singleton_class singleton_method singleton_methods source_location source_range super_method syntax_tree tap then to_enum to_proc to_s unbind yield_self))
  @enumerator MapSet.new(~w(! != !~ + <=> == === __id__ __send__ all? any? chain chunk chunk_while class clone collect collect_concat compact count cycle define_singleton_method detect display drop drop_while dup each each_cons each_entry each_slice each_with_index each_with_object entries enum_for eql? equal? extend feed filter filter_map find find_all find_index first flat_map freeze frozen? grep grep_v group_by hash include? inject inspect instance_eval instance_exec instance_of? instance_variable_defined? instance_variable_get instance_variable_set instance_variables is_a? itself kind_of? lazy map max max_by member? method methods min min_by minmax minmax_by next next_values nil? none? object_id one? partition peek peek_values private_methods protected_methods public_method public_methods public_send reduce reject remove_instance_variable respond_to? reverse_each rewind select send singleton_class singleton_method singleton_methods size slice_after slice_before slice_when sort sort_by sum take take_while tally tap then to_a to_enum to_h to_s to_set uniq with_index with_object yield_self zip))

  @doc "Does an instance of the builtin class respond to name?"
  @io ~w(puts print write << printf p flush fsync sync sync= binmode binmode? set_encoding tty? isatty closed? fileno
         gets read each_line path to_path close)
  @file_only ~w(readline seek pos tell rewind eof? eof size)

  def responds?("Enumerable", m), do: MapSet.member?(@enumerable, m)
  def responds?("Array", m), do: MapSet.member?(@array, m)
  def responds?("Hash", m), do: MapSet.member?(@hash, m)
  def responds?("String", m), do: MapSet.member?(@string, m)
  def responds?("Integer", m), do: MapSet.member?(@integer, m)
  def responds?("Float", m), do: MapSet.member?(@float, m)
  def responds?("Symbol", m), do: MapSet.member?(@symbol, m)
  def responds?("Range", m), do: MapSet.member?(@range, m)
  def responds?("NilClass", m), do: MapSet.member?(@nilclass, m)
  def responds?("TrueClass", m), do: MapSet.member?(@trueclass, m)
  def responds?("FalseClass", m), do: MapSet.member?(@falseclass, m)
  def responds?("Proc", m), do: MapSet.member?(@proc, m)
  def responds?("Regexp", m), do: MapSet.member?(@regexp, m)
  def responds?("MatchData", m), do: MapSet.member?(@matchdata, m)
  def responds?("Encoding", m), do: MapSet.member?(@encoding, m)
  def responds?("Method", m), do: MapSet.member?(@method, m)
  def responds?("Enumerator", m), do: MapSet.member?(@enumerator, m)
  # (what Builtins.io/6 has, not all of CRuby's: libraries ask before they call)
  def responds?(c, m) when c in ["IO", "File"], do: m in @io or (c == "File" and m in @file_only) or public_object?(m)
  def responds?(_, _), do: nil

  @core_bangs [@enumerable, @array, @hash, @string, @integer, @float, @symbol, @range, @nilclass, @trueclass, @falseclass,
               @proc, @regexp, @matchdata, @encoding, @method, @enumerator]
              |> Enum.flat_map(&MapSet.to_list/1)
              |> Enum.filter(&(String.ends_with?(&1, "!") and &1 != "!"))
              |> MapSet.new()

  @doc """
  Does some builtin class have a method of this `!` name (`map!`, `gsub!`)?
  The program's own (`save!`, `fetch_value_at!`) the mutation analysis sees.
  """
  def core_bang?(m), do: MapSet.member?(@core_bangs, m)

  # what every class and module answers; a class, these too
  @public_object MapSet.new(~w(! != !~ <=> == === __id__ __send__ class clone define_singleton_method display dup enum_for eql?
              equal? extend freeze frozen? hash inspect instance_eval instance_exec instance_of?
              instance_variable_defined? instance_variable_get instance_variable_set instance_variables is_a?
              itself kind_of? method methods nil? object_id private_methods protected_methods public_method
              public_methods public_send remove_instance_variable respond_to? send singleton_class
              singleton_method singleton_methods tap then to_enum to_s yield_self))
  def public_object?(m), do: MapSet.member?(@public_object, m)

  @module_methods MapSet.new(~w(< <= > >= alias_method ancestors attr attr_accessor singleton_class? attr_reader attr_writer autoload autoload?
              class_eval class_exec class_variable_defined? class_variable_get class_variable_set class_variables
              const_defined? const_get const_missing const_set const_source_location constants define_method
              deprecate_constant include include? included_modules instance_method instance_methods
              method_defined? module_eval module_exec name prepend private_class_method private_constant
              private_instance_methods private_method_defined? protected_instance_methods
              protected_method_defined? public_class_method public_constant public_instance_method
              public_instance_methods public_method_defined? refinements remove_class_variable remove_method
              set_temporary_name singleton_class? undef_method undefined_instance_methods))
  def module?(m), do: MapSet.member?(@module_methods, m) or public_object?(m)
  def class?(m), do: m in ~w(new allocate superclass subclasses attached_object) or module?(m)

  # The core classes' own methods (`Math.sqrt`, `File.read`), those that RuBEAM has:
  # code asks for one to do something else without it. What a shim defines in Ruby is found
  # as any class's. (test/fixtures/core_class_respond_to.rb calls each)
  @own %{
    "Math" => ~w(sqrt cbrt log log2 log10 hypot sin cos tan atan exp),
    "Process" => ~w(clock_gettime pid uid euid gid egid last_status),
    "File" => ~w(open new read binread readlines foreach write binwrite exist? file? directory? symlink? readable? writable? size size?
                 zero? empty? basename dirname extname join split expand_path absolute_path absolute_path? realpath fnmatch fnmatch?
                 chmod delete unlink rename),
    "Dir" => ~w([] glob pwd getwd exist? entries children each_child foreach mkdir rmdir delete unlink),
    "IO" => ~w(read binread readlines foreach write binwrite),
    "Regexp" => ~w(compile escape quote union),
    "Encoding" => ~w(name_list find default_external default_internal default_external= default_internal=),
    "Integer" => ~w(sqrt try_convert),
    "Array" => ~w([] try_convert),
    "Hash" => ~w([] try_convert ruby2_keywords_hash ruby2_keywords_hash?),
    "String" => ~w(try_convert),
    "Exception" => ~w(to_tty?)
  }
  @own Map.new(@own, fn {c, ms} -> {c, MapSet.new(ms)} end)
  @own_names @own |> Map.values() |> Enum.reduce(&MapSet.union/2)

  @doc "Does class c have m as a core class of its own or above it does (`up?`: is c that class, or under it)"
  def own?(m, up?), do: MapSet.member?(@own_names, m) and Enum.any?(@own, fn {c, ms} -> MapSet.member?(ms, m) and up?.(c) end)

  def exception?(m), do: m in ~w(backtrace backtrace_locations cause detailed_message exception full_message message set_backtrace)

  @doc "The core exceptions that have this reader of their own"
  def exceptions_with("name"), do: ["NameError"]
  def exceptions_with("path"), do: ["LoadError"]
  def exceptions_with("receiver"), do: ["KeyError"]
  def exceptions_with("key"), do: ["KeyError", "NoMatchingPatternKeyError"]
  def exceptions_with("matchee"), do: ["NoMatchingPatternKeyError"]
  def exceptions_with(_), do: []

  # Object's, Kernel's and BasicObject's, private ones too
  @object MapSet.new(~w(! != !~ <=> == === Array Complex Float Hash Integer Pathname Rational String __callee__ __dir__ __id__
            __method__ __send__ ` abort at_exit autoload autoload? binding block_given? caller caller_locations catch
            class clone define_singleton_method display dup enum_for eql? equal? eval exec exit exit! extend fail fork
            format freeze frozen? gets global_variables hash initialize initialize_clone initialize_copy initialize_dup
            inspect instance_eval instance_exec instance_of? instance_variable_defined? instance_variable_get
            instance_variable_set instance_variables instance_variables_to_inspect is_a? iterator? itself kind_of? lambda
            load local_variables loop method method_missing methods nil? object_id open p pp print printf private_methods
            proc protected_methods public_method public_methods public_send putc puts raise rand readline readlines
            remove_instance_variable require require_relative respond_to? respond_to_missing? select send set_trace_func
            singleton_class singleton_method singleton_method_added singleton_method_removed singleton_method_undefined
            singleton_methods sleep spawn sprintf srand syscall system tap test then throw to_enum to_s trace_var trap
            untrace_var warn yield_self))
  def object?(m), do: MapSet.member?(@object, m)

  # for `respond_to?(m, true)` and `defined?(m)`: without those the BEAM has no way to do
  def kernel_private?(m), do: MapSet.member?(@object, m) and m not in ~w(fork syscall set_trace_func trace_var untrace_var)
end
