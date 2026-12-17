class BleDiagnosticPseudonyms {
  final Map<String, String> _aliases = {};
  var _nextAlias = 1;

  String aliasFor(String peripheralId) =>
      _aliases.putIfAbsent(peripheralId, () => 'P${_nextAlias++}');

  void reset() {
    _aliases.clear();
    _nextAlias = 1;
  }
}
