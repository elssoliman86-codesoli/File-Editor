/// An optional second model that helps with research: the user's own web chat
/// (ChatGPT, Claude, Gemini…) driven in a browser view. The API model remains
/// the one that writes the file.
abstract class AiHelper {
  /// Sends [prompt] and returns the full answer text. Throws on failure.
  Future<String> ask(String prompt);
}
