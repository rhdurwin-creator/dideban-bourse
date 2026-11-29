
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:flutter_tts/flutter_tts.dart';

const String tsetmcBaseUrl = 'https://cdn.tsetmc.com/api';
const String tavanInsCode = '41927452991671109';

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
  // آدرس Worker منتشرشده در Cloudflare.
  static const String apiBaseUrl =
      'https://dideban-bourse-api.rhdurwin-bourse.workers.dev';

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
    setState(() {
      isLoading = true;
      connectionStatus = 'در حال دریافت مستقیم داده از TSETMC...';
    });

    try {
      final headers = {
        'Accept': 'application/json',
        'User-Agent': 'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/120.0.0.0 Mobile Safari/537.36',
        'Referer': 'https://www.tsetmc.com/',
      };
      final responses = await Future.wait([
        http.get(Uri.parse('$tsetmcBaseUrl/Index/GetIndexB1LastAll/SelectedIndexes/1'), headers: headers)
            .timeout(const Duration(seconds: 15)),
        http.get(Uri.parse('$tsetmcBaseUrl/Instrument/GetInstrumentSearch/%D8%AA%D9%88%D8%A7%D9%86'), headers: headers)
            .timeout(const Duration(seconds: 15)),
        http.get(Uri.parse('$tsetmcBaseUrl/ClosingPrice/GetClosingPriceInfo/$tavanInsCode'), headers: headers)
            .timeout(const Duration(seconds: 15)),
      ]);
      for (final response in responses) {
        if (response.statusCode != 200) {
          throw Exception('TSETMC پاسخ HTTP ${response.statusCode} برگرداند.');
        }
      }
      final indexPayload = jsonDecode(utf8.decode(responses[0].bodyBytes));
      final searchPayload = jsonDecode(utf8.decode(responses[1].bodyBytes));
      final quotePayload = jsonDecode(utf8.decode(responses[2].bodyBytes));
      final indexRows = indexPayload['indexB1'];
      final searchRows = searchPayload['instrumentSearch'];
      var quote = quotePayload['closingPriceInfo'] ?? quotePayload;
      if (indexRows is! List || searchRows is! List || quote is! Map) {
        throw Exception('ساختار پاسخ TSETMC معتبر نیست.');
      }
      String normalizeTsetmcText(Object? value) => (value ?? '')
          .toString()
          .replaceAll('ك', 'ک')
          .replaceAll('ي', 'ی')
          .replaceAll(RegExp(r'[\u200c\s]+'), '')
          .toLowerCase();
      final tavanMatches = searchRows.where((row) {
        if (row is! Map) return false;
        final codes = ['insCode', 'insCode2', 'insCode3', 'insCode4']
            .map((key) => (row[key] ?? '').toString().trim());
        final hasExpectedCode = codes.contains(tavanInsCode);
        final shortName = normalizeTsetmcText(row['lVal18AFC']);
        final fullName = normalizeTsetmcText(row['lVal30']);
        final hasTavanName = shortName.contains('توان') &&
            fullName.contains('توان') &&
            fullName.contains('مفید');
        return hasExpectedCode && hasTavanName;
      }).toList();
      if (tavanMatches.isEmpty) {
        final samples = searchRows.take(5).map((row) {
          if (row is! Map) return row.toString();
          return {
            'lVal18AFC': row['lVal18AFC'],
            'lVal30': row['lVal30'],
            'insCode': row['insCode'],
            'insCode2': row['insCode2'],
            'insCode3': row['insCode3'],
            'insCode4': row['insCode4'],
          }.toString();
        }).join(' | ');
        throw Exception('جست‌وجوی TSETMC کد و نام نماد را تطبیق نداد. نمونه پاسخ: $samples');
      }
      var quoteSource = 'ClosingPrice/GetClosingPriceInfo';
      if ((quote['insCode'] ?? '').toString() != tavanInsCode) {
        final dailyResponse = await http.get(
          Uri.parse('$tsetmcBaseUrl/ClosingPrice/GetClosingPriceDailyList/$tavanInsCode/1'),
          headers: headers,
        ).timeout(const Duration(seconds: 15));
        if (dailyResponse.statusCode != 200) {
          throw Exception('کد نماد تأیید شد، اما منبع جایگزین قیمت HTTP ${dailyResponse.statusCode} برگرداند.');
        }
        final dailyPayload = jsonDecode(utf8.decode(dailyResponse.bodyBytes));
        final dailyRows = dailyPayload['closingPriceDaily'];
        if (dailyRows is! List || dailyRows.isEmpty || dailyRows.first is! Map) {
          throw Exception('کد نماد تأیید شد، اما تاریخچه قیمت روزانه خالی یا نامعتبر است.');
        }
        quote = Map<String, dynamic>.from(dailyRows.first as Map);
        quoteSource = 'ClosingPrice/GetClosingPriceDailyList (fallback)';
      }
      Map<String, dynamic>? totalIndex;
      final indexNames = <String>[];
      for (final row in indexRows) {
        if (row is Map) {
          final rawName = (row['lVal30'] ?? '').toString();
          indexNames.add(rawName);
          final normalizedName = rawName
              .replaceAll(RegExp(r'\s+'), '')
              .replaceAll('ك', 'ک')
              .replaceAll('ي', 'ی');
          if (normalizedName.contains('شاخصکل')) {
            totalIndex = Map<String, dynamic>.from(row);
            break;
          }
        }
      }
      final missing = <String>[];
      if (totalIndex == null) missing.add('شاخص کل');
      if (quote['pClosing'] == null) missing.add('قیمت پایانی توان (pClosing)');
      if (quote['pDrCotVal'] == null) missing.add('آخرین قیمت توان (pDrCotVal)');
      if (missing.isNotEmpty) {
        final quoteKeys = quote.keys.map((key) => key.toString()).join(', ');
        final names = indexNames.take(12).join(' | ');
        throw Exception(
          'فیلدهای پیدا نشده: ${missing.join('، ')}. '
          'کلیدهای پاسخ قیمت: $quoteKeys. '
          'نام‌های شاخص دریافتی: $names',
        );
      }
      final validTotalIndex = totalIndex!;
      final result = {
        'ok': true,
        'source': 'TSETMC CDN REST',
        'retrievedAt': DateTime.now().toIso8601String(),
        'index': {
          'name': validTotalIndex['lVal30'],
          'value': validTotalIndex['xDrNivJIdx004'],
          'change': validTotalIndex['indexChange'],
          'changePercent': validTotalIndex['xVarIdxJRfV'],
          'high': validTotalIndex['xPhNivJIdx004'],
          'low': validTotalIndex['xPbNivJIdx004'],
          'updateTime': validTotalIndex['hEven'],
        },
        'fund': {
          'symbol': 'توان',
          'insCode': tavanInsCode,
          'lastPrice': quote['pDrCotVal'],
          'closingPrice': quote['pClosing'],
          'yesterdayPrice': quote['priceYesterday'],
          'low': quote['priceMin'],
          'high': quote['priceMax'],
          'tradedVolume': quote['qTotTran5J'],
          'tradedValue': quote['qTotCap'],
          'marketDate': quote['finalLastDate'] ?? quote['dEven'],
          'marketStatus': quote['instrumentState'] is Map ? quote['instrumentState']['cEtavalTitle'] : null,
          'responseInstrumentCode': quote['insCode'] ?? tavanInsCode,
          'instrumentCodeMatches': true,
          'quoteSource': quoteSource,
        },
        'warning': quoteSource.contains('fallback')
            ? 'قیمت از تاریخچه روزانه نمادِ تأییدشده دریافت شده است؛ قیمت لحظه‌ای از پاسخ اصلی قابل تأیید نبود.'
            : null,
      };
      setState(() {
        connectionStatus = 'داده مستقیم از TSETMC دریافت شد';
        marketData = const JsonEncoder.withIndent('  ').convert(result);
      });
    } catch (e) {
      setState(() {
        connectionStatus = 'خطا در دریافت مستقیم داده';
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

      if (selectedLocale == null) {
        setState(() {
          resultText = 'سرویس تشخیص گفتار گوشی فعال است، اما زبان فارسی (fa-IR) در آن نصب یا پشتیبانی نمی‌شود. هیچ زبان دیگری انتخاب نخواهد شد.';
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
