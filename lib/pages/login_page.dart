import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../api/mwb_api.dart';
import '../state/auth.dart';
import '../theme/copy_theme.dart';

/// 账号页：登录 / 注册（注册需要图形验证码）。
class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _email = TextEditingController();
  final _nickname = TextEditingController();
  final _captchaInput = TextEditingController();

  bool _register = false;
  bool _busy = false;
  bool _obscure = true;

  String _captchaId = '';
  String _captchaData = '';
  bool _captchaLoading = false;

  @override
  void initState() {
    super.initState();
  }

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    _email.dispose();
    _nickname.dispose();
    _captchaInput.dispose();
    super.dispose();
  }

  void _toast(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  void _switchMode(bool register) {
    if (_register == register) return;
    setState(() => _register = register);
    if (register && _captchaData.isEmpty) _refreshCaptcha();
  }

  Future<void> _refreshCaptcha() async {
    if (_captchaLoading) return;
    setState(() => _captchaLoading = true);
    try {
      final c = await MwbApi.instance.captcha();
      if (!mounted) return;
      setState(() {
        _captchaId = c.captchaId;
        _captchaData = c.imageBase64;
        _captchaLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _captchaLoading = false);
      _toast('验证码加载失败：$e');
    }
  }

  Widget _captchaBox() {
    if (_captchaLoading && _captchaData.isEmpty) {
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 1.6),
          ),
          const SizedBox(height: 3),
          Text(
            '验证码加载中...',
            style: TextStyle(fontSize: 10, color: CopyStyle.subColor(context)),
          ),
        ],
      );
    }
    if (_captchaData.isEmpty) {
      return Text(
        '点击获取',
        style: TextStyle(fontSize: 12, color: CopyStyle.subColor(context)),
      );
    }
    return _captchaImage();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final username = _username.text.trim();
    final password = _password.text;
    if (username.isEmpty) return _toast('请输入用户名');
    if (password.isEmpty) return _toast('请输入密码');
    if (_register) {
      if (_email.text.trim().isEmpty) return _toast('请填写邮箱');
      if (!_email.text.contains('@')) return _toast('邮箱格式不正确');
      if (_nickname.text.trim().isEmpty) return _toast('请填写昵称');
      if (_captchaId.isEmpty || _captchaData.isEmpty) {
        _refreshCaptcha();
        return _toast('正在获取验证码，请稍后输入');
      }
      if (_captchaInput.text.trim().isEmpty) return _toast('请输入图形验证码');
    }
    setState(() => _busy = true);
    try {
      if (_register) {
        await Auth.instance.register(
          username: username,
          password: password,
          captchaId: _captchaId,
          captchaCode: _captchaInput.text.trim(),
          email: _email.text.trim(),
          nickname: _nickname.text.trim(),
        );
        if (!mounted) return;
        _toast('注册成功，已登录');
      } else {
        await Auth.instance.login(username, password);
        if (!mounted) return;
        _toast('登录成功');
      }
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      _toast('$e');
      // 验证码是一次性的，失败后换一张
      if (_register) _refreshCaptcha();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CopyStyle.pageBg(context),
      appBar: AppBar(title: Text(_register ? '注册账号' : '账号登录')),
      body: ListView(
        padding: const EdgeInsets.all(CopyStyle.hPad),
        children: [
          const SizedBox(height: 10),
          Center(
            child: Text(
              '漫屋吧账号',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: CopyStyle.titleColor(context),
                letterSpacing: 1,
              ),
            ),
          ),
          const SizedBox(height: 6),
          Center(
            child: Text(
              _register ? '注册后即可收藏、评论' : '登录后即可收藏、评论',
              style: TextStyle(
                fontSize: 12,
                color: CopyStyle.subColor(context),
              ),
            ),
          ),
          const SizedBox(height: 22),
          _modeBar(),
          const SizedBox(height: 14),
          _field(_username, '用户名', icon: Icons.person_outline, hint: '漫屋吧用户名'),
          const SizedBox(height: 10),
          _field(
            _password,
            '密码',
            icon: Icons.lock_outline,
            hint: '密码',
            obscure: _obscure,
            trailing: IconButton(
              icon: Icon(
                _obscure ? Icons.visibility_off : Icons.visibility,
                size: 18,
                color: CopyStyle.subColor(context),
              ),
              onPressed: () => setState(() => _obscure = !_obscure),
            ),
          ),
          if (_register) ...[
            const SizedBox(height: 10),
            _field(
              _email,
              '邮箱',
              icon: Icons.mail_outline,
              hint: '常用邮箱，如 gmail / QQ 邮箱',
            ),
            const SizedBox(height: 10),
            _field(
              _nickname,
              '昵称',
              icon: Icons.badge_outlined,
              hint: '站内显示的名字',
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _field(
                    _captchaInput,
                    '图形验证码',
                    icon: Icons.verified_outlined,
                    hint: '输入图中字符',
                  ),
                ),
                const SizedBox(width: 8),
                GestureDetector(
                  onTap: _captchaLoading ? null : _refreshCaptcha,
                  child: Container(
                    width: 112,
                    height: 44,
                    decoration: BoxDecoration(
                      color: CopyStyle.buttonBg,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: CopyStyle.buttonBorder),
                    ),
                    alignment: Alignment.center,
                    child: _captchaBox(),
                  ),
                ),
                IconButton(
                  onPressed: _captchaLoading ? null : _refreshCaptcha,
                  tooltip: '刷新验证码',
                  icon: const Icon(Icons.refresh, size: 20),
                  color: CopyStyle.subColor(context),
                ),
              ],
            ),
          ],
          const SizedBox(height: 22),
          SizedBox(
            height: 44,
            child: FilledButton(
              onPressed: _busy ? null : _submit,
              style: FilledButton.styleFrom(
                backgroundColor: CopyStyle.brand,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              child: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : Text(
                      _register ? '注册并登录' : '登录',
                      style: const TextStyle(fontSize: 14),
                    ),
            ),
          ),
          const SizedBox(height: 12),
          Center(
            child: Text(
              '账号与你平时在漫屋吧网站用的是同一个',
              style: TextStyle(
                fontSize: 11,
                color: CopyStyle.subColor(context),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _captchaImage() {
    final data = _captchaData;
    if (data.startsWith('data:')) {
      final idx = data.indexOf(',');
      if (idx > 0) {
        try {
          return Image.memory(
            base64Decode(data.substring(idx + 1)),
            fit: BoxFit.contain,
          );
        } catch (_) {}
      }
    }
    return Text(
      '刷新验证码',
      style: TextStyle(fontSize: 12, color: CopyStyle.brand),
    );
  }

  Widget _modeBar() {
    Widget item(String label, bool register) {
      final active = _register == register;
      return Expanded(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _switchMode(register),
          child: Container(
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: active ? CopyStyle.brand : CopyStyle.chipBg(context),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                color: active ? Colors.white : CopyStyle.titleColor(context),
              ),
            ),
          ),
        ),
      );
    }

    return Row(
      children: [item('登录', false), const SizedBox(width: 8), item('注册', true)],
    );
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    IconData? icon,
    String hint = '',
    bool obscure = false,
    Widget? trailing,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: CopyStyle.sectionBg(context),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: CopyStyle.dividerColor(context)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        children: [
          if (icon != null) ...[
            Icon(icon, size: 17, color: CopyStyle.subColor(context)),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: TextField(
              controller: controller,
              obscureText: obscure,
              style: TextStyle(
                fontSize: 13,
                color: CopyStyle.titleColor(context),
              ),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 13),
                hintText: hint.isEmpty ? label : hint,
                hintStyle: TextStyle(
                  fontSize: 13,
                  color: CopyStyle.subColor(context),
                ),
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}
