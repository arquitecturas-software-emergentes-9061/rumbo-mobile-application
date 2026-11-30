import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../injections.dart';
import '../infrastructure/published_plan_preview.dart';

class PublishedPlanImage extends StatefulWidget {
  const PublishedPlanImage({
    required this.siteId,
    required this.modelVersion,
    required this.planId,
    required this.floorName,
    this.fallback,
    super.key,
  });

  final String siteId, modelVersion, planId, floorName;
  final Widget? fallback;

  @override
  State<PublishedPlanImage> createState() => _PublishedPlanImageState();
}

class _PublishedPlanImageState extends State<PublishedPlanImage> {
  Future<Uint8List?>? _image;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant PublishedPlanImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.siteId != widget.siteId ||
        oldWidget.modelVersion != widget.modelVersion ||
        oldWidget.planId != widget.planId) {
      _load();
    }
  }

  void _load() {
    if (serviceLocator.isRegistered<PublishedPlanPreview>()) {
      _image = serviceLocator<PublishedPlanPreview>().load(
        widget.siteId,
        widget.modelVersion,
        widget.planId,
      );
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List?>(
    key: ValueKey((widget.siteId, widget.modelVersion, widget.planId)),
    future: _image,
    builder: (context, snapshot) {
      final fallback = widget.fallback ?? const SizedBox.shrink();
      final bytes = snapshot.data;
      if (bytes == null) return fallback;
      return Image.memory(
        bytes,
        fit: BoxFit.fill,
        semanticLabel: 'Plano publicado de ${widget.floorName}',
        errorBuilder: (_, _, _) => fallback,
      );
    },
  );
}
