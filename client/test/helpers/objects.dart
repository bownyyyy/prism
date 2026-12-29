import 'package:prism_client/domain/models/prism_object.dart';

const sampleTime = '2026-12-21T02:00:00.000Z';
final sampleNow = DateTime.parse(sampleTime);

PrismObject object(
  String type,
  String id,
  Json data, {
  int v = 1,
  String author = 'user',
  bool local = false,
  bool deleted = false,
  Json other = const {},
}) => PrismObject.fromJson({
  'type': type,
  'id': id,
  'v': v,
  'created': sampleTime,
  'updated': sampleTime,
  'author': author,
  'data': data,
  if (local) 'local': true,
  if (deleted) 'deleted': true,
  ...other,
});
