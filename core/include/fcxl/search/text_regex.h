#pragma once
/// @file text_regex.h
#include <chrono>
#include <cstddef>
#include <memory>
#include <optional>
#include <string_view>
namespace fcxl::search {

/// A regular expression that reads letters, and that cannot run away.
///
/// `std::regex` over UTF-8 saw bytes: "." was half of a Russian letter, "[а-я]" and "\w" matched
/// nothing Russian at all. And a hard expression ("(a+)+b") ended either in an exception nobody
/// caught or in a wait nobody sits out. This one is ICU, the engine behind NSRegularExpression —
/// so the search inside pictures, which has always used that, reads an expression the same way.
///
/// One match is given a fixed time; past it the answer is `GaveUp`, which is not "no match" and
/// has to be told apart from it.
///
/// Not for use from two threads at once: a match keeps its state in the expression.
class TextRegex {
public:
    enum class Outcome { NoMatch, Found, GaveUp };
    struct Answer {
        Outcome outcome = Outcome::NoMatch;
        std::size_t position = 0;   ///< Byte offset of the match, when there is one.
    };
    static constexpr std::chrono::milliseconds kDefaultTimeLimit{500};

    /// Nothing when the expression does not compile.
    [[nodiscard]] static auto compile(std::string_view pattern, bool case_sensitive,
                                      std::chrono::milliseconds time_limit = kDefaultTimeLimit)
        -> std::optional<TextRegex>;

    TextRegex(TextRegex&&) noexcept;
    auto operator=(TextRegex&&) noexcept -> TextRegex&;
    ~TextRegex();

    /// The first match in @p text, which is UTF-8; bytes that are not count as unknown characters.
    /// Raising @p cancelled from another thread ends the match with `GaveUp`.
    [[nodiscard]] auto find(std::string_view text, const bool* cancelled = nullptr) -> Answer;

private:
    struct State;
    explicit TextRegex(std::unique_ptr<State> state);
    std::unique_ptr<State> state_;
};

}  // namespace fcxl::search
