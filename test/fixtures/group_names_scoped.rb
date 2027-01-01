# Groups' names: not ASCII, and in a part with its own x flag
p(/\A(?<é>a)(?<é>b)\k<é>\z/.match?("abb"))
p(/(?-x:#(?<a>x))/x.named_captures)
p(/(?-x:#(?<a>x))/x.match("#x")&.[](:a))
p(/a # (?<no>x)
 b/x.names)
p(/(?<a>x)(?x: # (?<no>y)
 (?<b>z) )#(?<c>w)/.names, /(?x) a # (?<no>x)/.names)
