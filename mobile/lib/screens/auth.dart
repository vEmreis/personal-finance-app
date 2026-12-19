import 'package:flutter/material.dart';

import '../api.dart';
import '../common.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _register = false;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      await signIn(_register ? '/register' : '/login', {
        'email': _email.text,
        'password': _password.text,
        if (_register) 'full_name': _name.text,
      });
    } on ApiException catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Form(
                key: _form,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 16, children: [
                  const Center(
                    child: CircleAvatar(
                      radius: 36,
                      backgroundColor: brandColor,
                      foregroundColor: Colors.white,
                      child: Icon(Icons.insights, size: 36),
                    ),
                  ),
                  Text('Kişisel Finans',
                      textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineMedium),
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: Text('Harcamalarınızı takip edin, gelecek ayı görün.', textAlign: TextAlign.center),
                  ),
                  if (_register)
                    TextFormField(
                      controller: _name,
                      decoration: const InputDecoration(labelText: 'Ad soyad'),
                      validator: (v) => v!.trim().isEmpty ? 'Adınızı yazın' : null,
                    ),
                  TextFormField(
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    autocorrect: false,
                    decoration: const InputDecoration(labelText: 'E-posta'),
                    validator: (v) => v!.contains('@') ? null : 'Geçerli bir e-posta yazın',
                  ),
                  TextFormField(
                    controller: _password,
                    obscureText: true,
                    decoration: const InputDecoration(labelText: 'Şifre'),
                    validator: (v) => _register && v!.length < 8 ? 'En az 8 karakter' : null,
                  ),
                  FilledButton(onPressed: _busy ? null : _submit, child: Text(_register ? 'Kayıt ol' : 'Giriş yap')),
                  TextButton(
                    onPressed: _busy ? null : () => setState(() => _register = !_register),
                    child: Text(_register ? 'Hesabım var, giriş yap' : 'Hesabım yok, kayıt ol'),
                  ),
                ]),
              ),
            ),
          ),
        ),
      );
}
