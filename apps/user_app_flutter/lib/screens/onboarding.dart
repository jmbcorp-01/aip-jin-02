import 'package:flutter/material.dart';

import '../api/aip_api.dart';
import '../main.dart';
import '../ui/kit.dart';

class WelcomePage extends StatelessWidget {
  const WelcomePage({super.key});

  @override
  Widget build(BuildContext context) {
    final r = gateway.rewardAmount('first_registration');
    return StepPage(
      showBack: false,
      title: '집에 있는 제품을 찍으면\n${won(r)}을 드려요',
      subtitle: '등록한 제품은 내 AI 비서가 떨어질 때쯤 챙겨 줘요.',
      child: const Center(child: Icon(Icons.photo_camera_outlined, size: 120, color: Palette.sun)),
      primaryLabel: '시작하기',
      onPrimary: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PhonePage())),
    );
  }
}

class PhonePage extends StatefulWidget {
  const PhonePage({super.key});
  @override
  State<PhonePage> createState() => _PhonePageState();
}

class _PhonePageState extends State<PhonePage> {
  final _c = TextEditingController();

  void _verify() {
    try {
      gateway.verifyAccount(_c.text.replaceAll(RegExp(r'\D'), ''));
      Navigator.of(context).popUntil((r) => r.isFirst);
    } catch (e) {
      showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return StepPage(
      title: '휴대폰 번호를 알려 주세요',
      subtitle: '본인인증으로 한 사람당 계정 하나만 쓸 수 있어요.',
      child: Column(children: [
        TextField(
          controller: _c,
          autofocus: true,
          keyboardType: TextInputType.phone,
          style: const TextStyle(fontSize: 22, letterSpacing: 1),
          decoration: const InputDecoration(hintText: '01012345678'),
          onSubmitted: (_) => _verify(),
        ),
        const SizedBox(height: 12),
        const Text('데모에서는 형식만 확인하고 바로 인증돼요.', style: TextStyle(color: Palette.mute)),
      ]),
      primaryLabel: '인증하기',
      onPrimary: _verify,
    );
  }
}
