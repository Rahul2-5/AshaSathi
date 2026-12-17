import 'package:flutter/material.dart';
import 'package:frontend/constants/app_colors.dart';
import 'package:frontend/patient/patient_model.dart';
import 'package:frontend/utils/patient_photo.dart';

/// Local and remote photos follow the same size and failure policy. Flutter's
/// image cache handles reuse without scheduling dashboard-wide rebuilds.
class PatientAvatar extends StatelessWidget {
  const PatientAvatar({super.key, required this.patient, this.diameter = 48});

  final Patient patient;
  final double diameter;

  @override
  Widget build(BuildContext context) {
    final photo = resolvePatientPhoto(
      patient.photoPath,
      decodeWidth: (diameter * MediaQuery.devicePixelRatioOf(context)).ceil(),
    );
    final name = patient.name.trim();
    final dark = Theme.of(context).brightness == Brightness.dark;
    final fallback = ColoredBox(
      color: dark ? const Color(0xFF123E40) : const Color(0xFFDAF4EF),
      child: Center(
        child: name.isEmpty
            ? Icon(Icons.person_outline, color: AppColors.brand(context))
            : Padding(
                padding: const EdgeInsets.all(6),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    name.characters.first.toUpperCase(),
                    style: TextStyle(
                      fontSize: diameter * .42,
                      fontWeight: FontWeight.w700,
                      color: dark
                          ? AppColors.accentCyan
                          : const Color(0xFF07675E),
                    ),
                  ),
                ),
              ),
      ),
    );
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: diameter,
        child: ClipOval(
          child: photo == null
              ? fallback
              : Image(
                  image: photo,
                  fit: BoxFit.cover,
                  frameBuilder: (_, child, frame, _) =>
                      frame == null ? fallback : child,
                  errorBuilder: (_, _, _) => fallback,
                ),
        ),
      ),
    );
  }
}
