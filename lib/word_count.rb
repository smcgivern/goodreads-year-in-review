require 'cgi'
require 'csv'
require 'date'
require 'json'
require 'oga'
require 'open-uri'
require 'selenium-webdriver'

module WordCount
  SEARCH_BASE = 'https://www.kobo.com/gb/en/search?fcmedia=Book&query='
  BOOK_BASE = 'https://kobostats.azurewebsites.net/bookstats/'

  RESULT_SELECTOR = 'a[data-testid="title"]'
  WORDS_SELECTOR = '[data-testid="book-details-stat-Words"]'

  CACHE_FILE = 'output/word-counts.csv'
  PAUSE = 5 # seconds between books

  Blocked = Class.new(StandardError)

  class << self
    def driver
      @driver ||= Selenium::WebDriver.for(:chrome)
    end

    def review_to_row(review)
      ['book title_without_series', 'book authors author name', 'started_at', 'read_at'].map.with_index do |selector|
        val = review.css(selector).text

        val && val.length > 0 && selector.end_with?('_at') ? Date.parse(val).to_s : val
      end
    end

    def append_word_count(row)
      title, author, started, finished = row
      key = [title, author]

      unless cache[key]
        sleep PAUSE if @driver
        word_count = fetch_word_count(title, author)
        save_to_cache(key, word_count) if word_count
      end

      [title, author, started, finished, cache[key]]
    end

    def quit
      @driver&.quit
      @driver = nil
    end

    private

    def fetch_word_count(title, author)
      parsed = parse_page("#{SEARCH_BASE}#{CGI.escape(title)}+#{CGI.escape(author)}", RESULT_SELECTOR)
      search_result = parsed.css(RESULT_SELECTOR).first
      search_title = search_result&.text

      unless search_title&.downcase&.include?(title.downcase)
        p [search_title, title]
        return
      end

      parsed = parse_page(search_result.attribute('href').value, WORDS_SELECTOR)
      word_count_text = parsed.css("#{WORDS_SELECTOR} span").first&.text&.strip

      if word_count_text&.end_with?('k')
        word_count_text.to_i * 1000
      else
        word_count_text
      end
    end

    def cache
      @cache ||=
        if File.exist?(CACHE_FILE)
          CSV.read(CACHE_FILE).to_h { |title, author, count| [[title, author], count] }
        else
          {}
        end
    end

    def save_to_cache(key, word_count)
      cache[key] = word_count
      CSV.open(CACHE_FILE, 'ab') { |csv| csv << [*key, word_count] }
    end

    def parse_page(url, selector)
      driver.get(url)

      begin
        Selenium::WebDriver::Wait.new(timeout: 8).until { driver.find_elements(css: selector).any? }
      rescue Selenium::WebDriver::Error::TimeoutError
        raise Blocked if driver.page_source.include?('challenges.cloudflare.com')
      end

      Oga.parse_html(driver.page_source)
    end
  end
end
