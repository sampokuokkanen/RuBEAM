# TimeWithZone#strftime: each kind of format, and one that isn't valid
require "active_support/all"
class Form < String; end
Time.zone = "Tokyo"
[Time.zone.local(2026, 1, 2, 3, 4, 5), Time.zone.at(0), Time.zone.at(Rational(1, 3))].each do |time|
  ["%Y-%m-%d", "%Y".html_safe, Form.new("%H:%M"), "%Z %z".html_safe, "%L %N", "", "é"].each do |format|
    text = time.strftime(format)
    p [text, text.class]
  end
  ["%", "%Y %", "%5"].each do |format|
    time.strftime(format)
  rescue ArgumentError => e
    p e.message
  end
  p I18n.l(time, format: "%Y %b".html_safe)
end
