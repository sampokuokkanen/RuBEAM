# frozen_string_literal: true

# As pagy's, with the autoloads and the constants written out: a compiled program can't follow computed ones

require_relative '../../classes/request'

class Pagy
  autoload :OffsetPaginator, File.join(__dir__, 'offset')
  autoload :CountlessPaginator, File.join(__dir__, 'countless')
  autoload :CountishPaginator, File.join(__dir__, 'countish')
  autoload :KeysetPaginator, File.join(__dir__, 'keyset')
  autoload :KeynavJsPaginator, File.join(__dir__, 'keynav_js')
  autoload :CalendarPaginator, File.join(__dir__, 'calendar')
  autoload :ElasticsearchRailsPaginator, File.join(__dir__, 'elasticsearch_rails')
  autoload :MeilisearchPaginator, File.join(__dir__, 'meilisearch')
  autoload :RailsActiveSearchPaginator, File.join(__dir__, 'rails_active_search')
  autoload :SearchkickPaginator, File.join(__dir__, 'searchkick')
  autoload :TypesenseRailsPaginator, File.join(__dir__, 'typesense_rails')

  def self.__paginator(name)
    case name
    when :offset then OffsetPaginator
    when :countless then CountlessPaginator
    when :countish then CountishPaginator
    when :keyset then KeysetPaginator
    when :keynav_js then KeynavJsPaginator
    when :calendar then CalendarPaginator
    when :elasticsearch_rails then ElasticsearchRailsPaginator
    when :meilisearch then MeilisearchPaginator
    when :rails_active_search then RailsActiveSearchPaginator
    when :searchkick then SearchkickPaginator
    when :typesense_rails then TypesenseRailsPaginator
    else const_get(name) # (raises, as there)
    end
  end

  # Pagy::Method defines the #pagy method to be included in the app controller/view.
  Method = Module.new do
             protected

             define_method :pagy do |paginator = :offset, collection, **options|
               options = Pagy::OPTIONS.merge(options) unless paginator == :calendar

               options[:root_key]  = JSONAPI_KEY if options[:jsonapi] # enforce the root_key for JSON:API
               options[:request] ||= request                     # custom request Hash or self.request
               options[:request]   = Request.new(options)        # Pagy::Request

               # (made at the end: an Array holds the options as they are when they're put in it)
               arguments = paginator == :calendar ? [self, collection, options] : [collection, options]
               Pagy.__paginator(paginator).paginate(*arguments)
             end
           end
end
