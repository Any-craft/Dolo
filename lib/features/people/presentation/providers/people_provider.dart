import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/people_repository.dart';

/// Everyone on this phone except you, with balances.
final peopleProvider = FutureProvider.autoDispose<List<Person>>((ref) async {
  return PeopleRepository.list();
});
