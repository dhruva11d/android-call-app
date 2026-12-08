import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';

import '../../../../core/router/navigator.dart';
import '../../../../localization/language/languages.dart';
import '../../../../utility/form_validators.dart';
import '../../../common/ui/widgets/app_button.dart';
import '../../../common/ui/widgets/app_textfield.dart';
import '../../../common/ui/widgets/server_hint.dart';
import '../../cubit/auth_cubit.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _username = TextEditingController();
  final _password = TextEditingController();

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  void _submit() {
    if (_formKey.currentState!.validate()) {
      context.read<AuthCubit>().login(username: _username.text.trim(), password: _password.text);
    }
  }

  @override
  Widget build(BuildContext context) {
    final languages = Languages.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(languages.signIn)),
      body: BlocBuilder<AuthCubit, AuthState>(
        builder: (context, state) => Form(
          key: _formKey,
          child: ListView(
            padding: EdgeInsets.all(20.r),
            children: [
              AppTextField(
                controller: _username,
                label: languages.username,
                validator: (v) => AppFormFieldValidator.required(v?.trim(), languages),
              ),
              AppTextField(
                controller: _password,
                label: languages.password,
                isSecret: true,
                textInputAction: TextInputAction.done,
                onSubmitted: _submit,
                validator: (v) => AppFormFieldValidator.required(v, languages),
              ),
              if (state is AuthSignedOut && state.errorCode != null)
                Padding(
                  padding: EdgeInsets.only(bottom: 12.h),
                  child: Text(
                    languages.errorMessage(state.errorCode!),
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ),
              AppButton(label: languages.signIn, onTap: _submit, isBusy: state is AuthBusy),
              TextButton(
                onPressed: () => Navigator.pushNamed(context, Routes.register),
                child: Text(languages.createAccount),
              ),
              const ServerHint(),
            ],
          ),
        ),
      ),
    );
  }
}
