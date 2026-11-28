import '../data/app_db.dart';

String normalizeRequestQuery(String raw) => raw.trim().toLowerCase();

bool requestMatchesQuery(Request request, String normalizedQuery) {
  if (normalizedQuery.isEmpty) {
    return true;
  }
  return request.name.toLowerCase().contains(normalizedQuery) ||
      request.url.toLowerCase().contains(normalizedQuery);
}

List<Request> filterRequestsByQuery(Iterable<Request> requests, String query) {
  final normalized = normalizeRequestQuery(query);
  if (normalized.isEmpty) {
    return requests.toList();
  }
  return requests.where((r) => requestMatchesQuery(r, normalized)).toList();
}
