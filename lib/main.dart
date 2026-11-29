
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:flutter_tts/flutter_tts.dart';

void main() {
  runApp(const DidebanApp());
}

class DidebanApp extends StatelessWidget {
  const DidebanApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'دیده‌بان بورس',
      theme: ThemeData(
        brightness: Brightness.dark,
        colorSchemeSeed: Colors.teal,
        useMaterial3: true,
      ),
      home: const DashboardPage(),
    );
  }
}

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  // پس از راه‌اندازی سرور، آدرس واقعی API را جایگزین کن.
  static const String apiBaseUrl =
      'https://YOUR-API-HOST.example';

  final TextEditingController commandController =
      TextEditingController();

  final stt.SpeechToText speech = stt.SpeechToText();
  final FlutterTts tts = FlutterTts();

  bool isListening = false;
  bool isLoading = false;
  bool speechAvailable = false;

  String connectionStatus = 'اتصال به سرور برقرار نشده';
  String marketData = 'هنوز داده معتبر بازار دریافت نشده است.';
  String resultText = 'آماده دریافت فرمان';

  @override
  void initState() {
    super.initState();
    initializeTts();
  }

  Future<void> initializeTts() async {
    try {
      await tts.setLanguage('fa-IR');
      await tts.setSpeechRate(0.45);
    } catch (_) {
      // Text-to-speech is optional.
    }
  }

  Future<bool> initializeSpeech() async {
    try {
      final available = await speech.initialize(
        onStatus: (status) {
          if (!mounted) return;
          if (status == 'done' || status == 'notListening') {
            setState(() => isListening = false);
          }
        },
        onError: (error) {
          if (!mounted) return;
          setState(() {
            isListening = false;
            resultText = 'خطای تشخیص گفتار: ${error.errorMsg}';
          });
        },
        debugLogging: true,
      );
      speechAvailable = available;
      if (mounted) setState(() {});
      return available;
    } catch (e) {
      speechAvailable = false;
      if (mounted) {
        setState(() => resultText = 'راه‌اندازی تشخیص گفتار ناموفق بود: $e');
      }
      return false;
    }
  }

  Future<void> getMarketData() async {
    if (apiBaseUrl.contains('YOUR-API-HOST')) {
      setState(() {
        connectionStatus = 'آدرس سرور تنظیم نشده است';
        marketData = 'برای دریافت داده زنده، ابتدا سرور بازار باید راه‌اندازی شود.';
      });
      return;
    }

    setState(() {
      isLoading = true;
      connectionStatus = 'در حال دریافت اطلاعات...';
    });

    try {
      final response = await http
          .get(Uri.parse('$apiBaseUrl/snapshot'))
          .timeout(const Duration(seconds: 15));

      if (response.statusCode == 200) {
        final data = jsonDecode(
          utf8.decode(response.bodyBytes),
        );

        setState(() {
          connectionStatus = 'اتصال برقرار است';
          marketData = const JsonEncoder.withIndent('  ')
              .convert(data);
        });
      } else {
        throw Exception('خطای سرور: ${response.statusCode}');
      }
    } catch (e) {
      setState(() {
        connectionStatus = 'خطا در دریافت اطلاعات';
        marketData = e.toString();
      });
    } finally {
      if (mounted) setState(() => isLoading = false);
    }
  }

  Future<void> sendCommand() async {
    final command = commandController.text.trim();

    if (command.isEmpty) return;

    setState(() {
      isLoading = true;
      resultText = 'در حال پردازش فرمان...';
    });

    if (apiBaseUrl.contains('YOUR-API-HOST')) {
      setState(() {
        resultText =
            'سرور تحلیل هنوز تنظیم نشده است. فرمان دریافت شد، اما تحلیل واقعی امکان‌پذیر نیست.';
        isLoading = false;
      });
      return;
    }

    try {
      final response = await http
          .post(
            Uri.parse('$apiBaseUrl/command'),
            headers: {
              'Content-Type': 'application/json; charset=UTF-8',
            },
            body: jsonEncode({'command': command}),
          )
          .timeout(const Duration(seconds: 30));

      if (response.statusCode == 200) {
        final data = jsonDecode(
          utf8.decode(response.bodyBytes),
        );

        setState(() {
          resultText = data is Map
              ? (data['answer'] ?? data['message'] ?? data.toString()).toString()
              : data.toString();
        });
      } else {
        throw Exception('خطای سرور: ${response.statusCode}');
      }
    } catch (e) {
      setState(() {
        resultText = 'خطا در پردازش فرمان: $e';
      });
    } finally {
      if (mounted) setState(() => isLoading = false);
    }
  }

  Future<void> startListening() async {
    // The Android recognition service normally listens in-app; it does not
    // have to open a separate Google dialog.
    final available = await initializeSpeech();
    if (!available) {
      if (mounted) {
        setState(() {
          resultText = 'تشخیص گفتار در دسترس نیست. مجوز میکروفن و سرویس گفتار گوشی را بررسی کنید.';
        });
      }
      return;
    }

    try {
      final locales = await speech.locales();
      String? selectedLocale;

      for (final locale in locales) {
        final id = locale.localeId.toLowerCase().replaceAll('-', '_');
        if (id == 'fa_ir' || id.startsWith('fa_')) {
          selectedLocale = locale.localeId;
          break;
        }
      }

      // If Persian is unavailable, use English as a diagnostic fallback.
      selectedLocale ??= locales
          .where((locale) =>
              locale.localeId.toLowerCase().replaceAll('-', '_').startsWith('en_'))
          .map((locale) => locale.localeId)
          .firstOrNull;

      selectedLocale ??= locales.isNotEmpty ? locales.first.localeId : null;

      if (selectedLocale == null) {
        setState(() {
          resultText = 'سرویس گفتار فعال است، اما هیچ زبان قابل‌استفاده‌ای گزارش نشده است.';
        });
        return;
      }

      await speech.listen(
        localeId: selectedLocale,
        listenFor: const Duration(seconds: 30),
        onResult: (value) {
          if (!mounted) return;
          setState(() {
            commandController.text = value.recognizedWords;
            resultText = 'زبان تشخیص: $selectedLocale';
          });
          if (value.finalResult) stopListening();
        },
      );
      if (mounted) {
        setState(() {
          isListening = true;
          resultText = 'گوش می‌دهم. زبان تشخیص: $selectedLocale';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          isListening = false;
          resultText = 'شروع ضبط صدا ناموفق بود: $e';
        });
      }
    }
  }

  Future<void> stopListening() async {
    await speech.stop();
    if (mounted) setState(() => isListening = false);
  }

  Future<void> speakResult() async {
    await tts.stop();
    await tts.speak(resultText);
  }

  @override
  void dispose() {
    commandController.dispose();
    speech.stop();
    tts.stop();
    super.dispose();
  }

  Widget sectionTitle(String title) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Text(
        title,
        style: const TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('دیده‌بان بورس'),
          centerTitle: true,
          actions: [
            IconButton(
              onPressed: getMarketData,
              icon: const Icon(Icons.refresh),
              tooltip: 'به‌روزرسانی',
            ),
          ],
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      sectionTitle('وضعیت سامانه'),
                      Row(
                        children: [
                          const Icon(Icons.circle,
                              color: Colors.orange, size: 12),
                          const SizedBox(width: 8),
                          Expanded(child: Text(connectionStatus)),
                        ],
                      ),
                      const SizedBox(height: 12),
                      const Text('وضعیت داده‌های بازار'),
                      const SizedBox(height: 8),
                      SelectableText(marketData),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: isLoading ? null : getMarketData,
                        icon: const Icon(Icons.sync),
                        label: const Text('دریافت اطلاعات بازار'),
                      ),
                    ],
                  ),
                ),
              ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      sectionTitle('فرمان صوتی و متنی'),
                      TextField(
                        controller: commandController,
                        minLines: 1,
                        maxLines: 3,
                        decoration: const InputDecoration(
                          hintText: 'فرمان خود را وارد کنید...',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            onPressed: isListening
                                ? stopListening
                                : startListening,
                            icon: Icon(isListening
                                ? Icons.mic_off
                                : Icons.mic),
                            label: Text(isListening
                                ? 'توقف ضبط'
                                : 'فرمان صوتی'),
                          ),
                          FilledButton.icon(
                            onPressed: isLoading ? null : sendCommand,
                            icon: const Icon(Icons.send),
                            label: const Text('ارسال فرمان'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      sectionTitle('پاسخ و تحلیل سامانه'),
                      SelectableText(resultText),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed: speakResult,
                        icon: const Icon(Icons.volume_up),
                        label: const Text('خواندن پاسخ'),
                      ),
                    ],
                  ),
                ),
              ),
              if (isLoading)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: CircularProgressIndicator(),
                  ),
                ),
              const SizedBox(height: 20),
              const Text(
                'توجه: این نسخه هنوز به منبع داده زنده بورس و موتور تحلیل متصل نیست.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.orange),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
