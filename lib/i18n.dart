import 'package:flutter/foundation.dart';

final lang = ValueNotifier('ar');
String tr(String ar, String en) => lang.value == 'ar' ? ar : en;
