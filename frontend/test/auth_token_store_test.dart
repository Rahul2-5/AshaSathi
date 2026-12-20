import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/config/app_config.dart';
import 'package:frontend/services/auth_token_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const live = AppConfig.productionApiBaseUrl;
  const qa = 'https://qa.example.invalid';
  const oauth = 'https://qa-auth.example.invalid';

  AuthTokenStore at(String api, [String? google]) =>
      AuthTokenStore(apiOrigin: api, googleOrigin: google ?? api);

  test('QA does not read or delete the unscoped production slot', () async {
    FlutterSecureStorage.setMockInitialValues({'auth_token': 'legacy-fixture'});
    SharedPreferences.setMockInitialValues({'auth_token': 'obsolete-fixture'});

    expect(await at(qa).read(), isNull);
    await at(qa).clear();
    expect(await at(live).read(), 'legacy-fixture');
    expect(await at(live).read(), 'legacy-fixture');
    expect(
      (await SharedPreferences.getInstance()).getString('auth_token'),
      isNull,
    );
    expect(await at(qa).read(), isNull);
  });

  test('different API or OAuth origins never reuse saved tokens', () async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    final liveStore = at(live);
    final qaStore = at(qa);
    final alternateQa = at(qa, oauth);
    await liveStore.write('live-fixture');
    await qaStore.write('qa-fixture');

    expect(await at(live).read(), 'live-fixture');
    expect(await at(qa).read(), 'qa-fixture');
    expect(await alternateQa.read(), isNull);

    await alternateQa.write('alternate-fixture');
    await alternateQa.clear();
    expect(await at(qa, oauth).read(), isNull);
    expect(await at(qa).read(), 'qa-fixture');
    expect(await at(live).read(), 'live-fixture');
  });

  test('original production can migrate the old preferences token', () async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({
      'auth_token': 'pre-keystore-fixture',
    });

    expect(await at(qa).read(), isNull);
    expect(await at(live).read(), 'pre-keystore-fixture');
    expect(await at(live).read(), 'pre-keystore-fixture');
    expect(
      (await SharedPreferences.getInstance()).getString('auth_token'),
      isNull,
    );
    await at(live).clear();
    expect(await at(live).read(), isNull);
  });
}
