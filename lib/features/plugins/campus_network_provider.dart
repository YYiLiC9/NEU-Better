import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../../core/auth/credential_store.dart';
import '../../core/settings/app_settings.dart';
import '../auth/auth_controller.dart';
import 'campus_network_controller.dart';

final campusNetworkControllerProvider =
    ChangeNotifierProvider<CampusNetworkController>((ref) {
      final account = ref.watch(
        authControllerProvider.select(
          (state) =>
              state is AuthAuthenticated ? state.session.studentId : null,
        ),
      );
      final settings = ref.read(appSettingsProvider);
      final controller = CampusNetworkController.forPlatform(
        readCredentials: ref.watch(credentialStoreProvider).read,
        account: account,
        platform: defaultTargetPlatform,
        initialAutoReconnect: settings.campusAutoReconnect,
        initialBackgroundKeepalive: settings.campusBackgroundKeepalive,
        initialBindIp: settings.campusBindIp,
      );
      ref.listen<AppSettingsController>(appSettingsProvider, (_, next) {
        controller.configureAutoReconnect(next.campusAutoReconnect);
        controller.configureBackgroundKeepalive(next.campusBackgroundKeepalive);
        controller.configureBindIp(next.campusBindIp);
      });
      return controller;
    });
