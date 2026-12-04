import 'package:material_ui/material_ui.dart';

import '../api/mwb_api.dart';
import '../utils/favorites.dart';

/// 登录状态的单一真相源：页面监听它来决定显示「未登录」还是用户信息。
class Auth extends ChangeNotifier {
  Auth._();

  static final Auth instance = Auth._();

  MwbApi get _api => MwbApi.instance;

  bool get loggedIn => _api.loggedIn;
  String get userName => _api.userName;
  String get avatar => _api.avatar;

  /// 启动时恢复登录态：token 从 SharedPreferences 异步读出，
  /// 读完必须通知一次，否则比它先构建的页面（收藏）会一直停在「未登录」。
  Future<void> restoreSession() async {
    await _api.restore();
    Favorites.invalidate();
    notifyListeners();
  }

  Future<void> login(String username, String password) async {
    await _api.login(username, password);
    Favorites.invalidate();
    notifyListeners();
    await _api.refreshProfile();
    notifyListeners();
  }

  /// 注册成功后站点会直接返回 token，视为已登录。
  Future<void> register({
    required String username,
    required String password,
    required String captchaId,
    required String captchaCode,
    String email = '',
    String nickname = '',
  }) async {
    await _api.register(
      username: username,
      password: password,
      captchaId: captchaId,
      captchaCode: captchaCode,
      email: email,
      nickname: nickname,
    );
    Favorites.invalidate();
    notifyListeners();
    await _api.refreshProfile();
    notifyListeners();
  }

  Future<void> logout() async {
    await _api.logout();
    Favorites.invalidate();
    notifyListeners();
  }
}
