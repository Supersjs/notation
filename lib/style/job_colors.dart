import 'package:flutter/material.dart';

/// The state signs of a job's steps: what is done, and what waits for the person. (Failures take the error colour of the scheme.)
Color doneColor(BuildContext context) => Theme.of(context).brightness == Brightness.dark ? const Color(0xFF81C784) : const Color(0xFF2E7D32);

Color waitsForYouColor(BuildContext context) => Theme.of(context).brightness == Brightness.dark ? const Color(0xFFFFCA28) : const Color(0xFF9A6700);
