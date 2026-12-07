import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../app_state.dart';
import 'api_service.dart';

class ApiTestPage extends StatefulWidget {
  const ApiTestPage({super.key});

  @override
  State<ApiTestPage> createState() => _ApiTestPageState();
}

class _ApiTestPageState extends State<ApiTestPage> {
  String result = 'Not tested yet';
  bool loading = false;

  Future<void> testApi() async {
    final t = context.read<AppState>().tr;
    setState(() {
      loading = true;
      result = t('Connecting to FixMate API...');
    });

    try {
      final data = await ApiService.checkHealth();

      if (!mounted) return;

      setState(() {
        result =
            '${t('Connection successful!')}\n'
            '${t('Response')}: ${data['status']}';
      });
    } catch (e) {
      if (!mounted) return;
      debugPrint('FixMate API health check failed: $e');

      setState(() {
        result = t('Connection failed. Please check your setup and try again.');
      });
    } finally {
      if (mounted) {
        setState(() => loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.watch<AppState>().tr;
    return Scaffold(
      appBar: AppBar(title: Text(t('FixMate API Test'))),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(t(result), textAlign: TextAlign.center),
              const SizedBox(height: 20),
              ElevatedButton(
                onPressed: loading ? null : testApi,
                child: Text(
                  loading ? t('Testing...') : t('Test API Connection'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
