import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:nfc_manager/nfc_manager.dart';
import 'package:nfc_manager/nfc_manager_android.dart';
import 'package:nfc_manager/ndef_record.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AtivaGym',
      theme: ThemeData(
        primarySwatch: Colors.blue,
      ),
      home: const NfcReaderScreen(),
      debugShowCheckedModeBanner: false,
    );
  }
}

class NfcReaderScreen extends StatefulWidget {
  const NfcReaderScreen({super.key});

  @override
  State<NfcReaderScreen> createState() => _NfcReaderScreenState();
}

class _NfcReaderScreenState extends State<NfcReaderScreen> with SingleTickerProviderStateMixin {
  // CONFIGURACAO DO SERVIDOR
  String _serverIp = "http://192.168.80.178:8000";

  String get _cleanBaseUrl { 
    String url = _serverIp.trim();
    if (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }
  
  // TOKEN DE AUTENTICAÇÃO (Refresh Token fornecido)
  String _refreshToken = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ0b2tlbl90eXBlIjoicmVmcmVzaCIsImV4cCI6MTc3OTkxMzczMSwiaWF0IjoxNzc5ODI3MzMxLCJqdGkiOiI3ZmE1MjljZTkyNjk0MTNjOTE0ZTgyNGZiM2NjYWUzZSIsInVzZXJfaWQiOjF9.J3s51q2UGMcZpuWZPxr91nE1BKxIuG47BsmYKjEtOCk";
  
  String? _accessToken; // Armazena o token de acesso temporário
  String _username = ""; // Armazena o usuário de autenticação automática
  String _password = ""; // Armazena a senha de autenticação automática
  
  // Controle de Duplicidade
  String? _lastReadTag;
  DateTime? _lastReadTime;

  String _statusMessage = "Aguardando Cartão";
  Color _backgroundColor = Colors.grey[800]!;
  bool _isProcessing = false;
  Timer? _resetTimer;

  // Variáveis de Animação
  late AnimationController _animationController;
  late Animation<double> _pulseAnimation;

  @override
  void initState() {
    super.initState();
    
    // Configura a animação de pulsação
    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);

    _pulseAnimation = Tween<double>(begin: 1.0, end: 1.15).animate(
      CurvedAnimation(parent: _animationController, curve: Curves.easeInOut),
    );

    _loadSettings().then((_) {
      _initNFC();
    });
  }

  Future<void> _loadSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      String savedIp = prefs.getString('serverIp') ?? "http://192.168.80.193:8000";

      setState(() {
        _serverIp = savedIp;
        _refreshToken = prefs.getString('refreshToken') ?? "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJ0b2tlbl90eXBlIjoicmVmcmVzaCIsImV4cCI6MTc3ODM1Njg3MSwiaWF0IjoxNzc4MjcwNDcxLCJqdGkiOiJjOWRlMzQzN2NmZjI0MjQxOGRkNmM3YzdkYzFmMDhkYiIsInVzZXJfaWQiOjF9.E60umitw-pBra-RCvrd8r01a-qFyiufEyjPPR89i7rU";
        _username = prefs.getString('username') ?? "";
        _password = prefs.getString('password') ?? "";
      });
      debugPrint('Configurações carregadas: BaseURL=$_serverIp');
    } catch (e) {
      debugPrint('Erro ao carregar configurações: $e');
    }
  }

  Future<void> _saveSettings(String ip, String token, [String username = "", String password = ""]) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      
      // Apenas apara espaços e remove barra final se houver
      String formattedIp = ip.trim();
      if (formattedIp.endsWith('/')) {
        formattedIp = formattedIp.substring(0, formattedIp.length - 1);
      }

      await prefs.setString('serverIp', formattedIp);
      await prefs.setString('refreshToken', token);
      await prefs.setString('username', username);
      await prefs.setString('password', password);
      setState(() {
        _serverIp = formattedIp;
        _refreshToken = token;
        _username = username;
        _password = password;
        _accessToken = null; // Força nova autenticação na próxima chamada
      });
      debugPrint('Configurações salvas e aplicadas: BaseURL=$_serverIp');
    } catch (e) {
      debugPrint('Erro ao salvar configurações: $e');
    }
  }

  @override
  void dispose() {
    _animationController.dispose();
    _resetTimer?.cancel();
    NfcManager.instance.stopSession();
    super.dispose();
  }

  // Função para fazer login com usuário e senha para obter um novo Refresh Token
  Future<bool> _loginWithCredentials() async {
    if (_username.isEmpty || _password.isEmpty) {
      debugPrint('Credenciais vazias. Não é possível fazer login automático.');
      return false;
    }
    
    try {
      final loginUrl = '$_cleanBaseUrl/gymnastics/token/';
      debugPrint('Tentando login automático em: $loginUrl');
      
      final response = await http.post(
        Uri.parse(loginUrl),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'username': _username,
          'password': _password,
        }),
      ).timeout(const Duration(seconds: 7));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final newRefreshToken = data['refresh'];
        final newAccessToken = data['access'];
        
        if (newRefreshToken != null && newAccessToken != null) {
          _accessToken = newAccessToken;
          await _saveSettings(_serverIp, newRefreshToken, _username, _password);
          debugPrint('Login automático realizado com sucesso! Novos tokens salvos.');
          return true;
        }
      }
      debugPrint('Erro no login automático: ${response.statusCode} - ${response.body}');
      return false;
    } catch (e) {
      debugPrint('Exceção ao realizar login automático: $e');
      return false;
    }
  }

  // Função para pegar um novo Access Token usando o Refresh Token
  Future<bool> _refreshAccessToken() async {
    try {
      final refreshUrl = '$_cleanBaseUrl/gymnastics/token/refresh/';
      debugPrint('Tentando renovar o token em: $refreshUrl');
      
      final response = await http.post(
        Uri.parse(refreshUrl),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'refresh': _refreshToken}),
      ).timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        _accessToken = data['access'];
        
        // Se a API retornar um novo refresh token (rotação de token), nós salvamos
        if (data.containsKey('refresh') && data['refresh'] != null) {
          final newRefreshToken = data['refresh'];
          await _saveSettings(_serverIp, newRefreshToken, _username, _password);
          debugPrint('Novo Refresh Token recebido e salvo via Rotação.');
        }
        
        debugPrint('Token renovado com sucesso!');
        return true;
      } else if (response.statusCode == 401 || response.statusCode == 403) {
        debugPrint('Refresh Token inválido ou expirado (${response.statusCode}). Tentando login automático...');
        return await _loginWithCredentials();
      } else {
        debugPrint('Erro ao renovar token: ${response.statusCode} - ${response.body}');
        return false;
      }
    } catch (e) {
      debugPrint('Exceção ao renovar token: $e');
      return false;
    }
  }

  Future<void> _initNFC() async {
    bool isAvailable = await NfcManager.instance.isAvailable();
    if (!isAvailable) {
      setState(() {
        _statusMessage = "NFC não suportado neste aparelho.";
        _backgroundColor = Colors.black;
      });
      return;
    }

    NfcManager.instance.startSession(
      pollingOptions: {
        NfcPollingOption.iso14443,
        NfcPollingOption.iso15693,
        NfcPollingOption.iso18092
      },
      onDiscovered: (NfcTag tag) async {
      if (_isProcessing) return;

      setState(() {
        _isProcessing = true;
        _statusMessage = "Lendo...";
        _backgroundColor = Colors.orange;
      });

      // Tentar ler dados gravados na memória (NDEF)
      var ndef = NdefAndroid.from(tag);
      String? recordText;

      if (ndef != null && ndef.cachedNdefMessage != null) {
        for (var record in ndef.cachedNdefMessage!.records) {
          // Verifica se é um registro de texto (TNF wellKnown + Type T)
          if (record.typeNameFormat == TypeNameFormat.wellKnown && 
              listEquals(record.type, [0x54])) { // 0x54 = 'T' (Text)
            
            // O registro de texto NDEF começa com o código do idioma (ex: 'en')
            // O primeiro byte indica o tamanho do código do idioma
            int languageCodeLength = record.payload[0] & 0x3F;
            recordText = utf8.decode(record.payload.sublist(1 + languageCodeLength));
            break;
          }
        }
      }

      if (recordText != null && recordText.isNotEmpty) {
        // VERIFICAÇÃO DE DUPLICIDADE (30 segundos)
        final now = DateTime.now();
        if (_lastReadTag == recordText && 
            _lastReadTime != null && 
            now.difference(_lastReadTime!).inSeconds < 30) {
          
          _updateUI(status: "Presença já Confirmada! \n\n Boa Laboral!💪", color: Colors.blue);
          return;
        }

        debugPrint('Texto lido da memória: $recordText');
        await _handleNfcRead(recordText);
        
        // Se a leitura foi processada (mesmo que com erro na API), atualizamos o timer
        _lastReadTag = recordText;
        _lastReadTime = DateTime.now();
      } else {
        // Se não achou texto NDEF, tenta pelo menos ver se tem algum dado bruto ou volta para o UID
        _updateUI(status: "Cartão sem texto gravado na memória", color: Colors.red);
      }
    });
  }

  Future<void> _handleNfcRead(String uid) async {
    try {
      // 1. Se não temos access token, tentamos pegar um
      if (_accessToken == null) {
        bool success = await _refreshAccessToken();
        if (!success) {
          _updateUI(status: "Erro de Autenticação\nVerifique o Refresh Token", color: Colors.red);
          return;
        }
      }

      final apiUrl = '$_cleanBaseUrl/gymnastics/employees/';
      final uri = Uri.parse('$apiUrl?branch_mat=$uid');

      // 2. Tenta fazer a chamada com o Access Token
      var response = await http.get(
        uri,
        headers: {
          'Authorization': 'Bearer $_accessToken',
        },
      ).timeout(const Duration(seconds: 5));

      // 3. Se der 401, o access token pode ter expirado. Tenta renovar UMA vez.
      if (response.statusCode == 401) {
        debugPrint('Access Token expirado. Tentando renovar...');
        bool success = await _refreshAccessToken();
        if (success) {
          response = await http.get(
            uri,
            headers: {
              'Authorization': 'Bearer $_accessToken',
            },
          ).timeout(const Duration(seconds: 5));
        }
      }

      // LOGS DE DEBUG
      debugPrint('--- DEBUG API ---');
      debugPrint('URL: $uri');
      debugPrint('Status Code: ${response.statusCode}');
      debugPrint('Resposta: ${response.body}');
      debugPrint('-----------------');

      if (response.statusCode == 200) {
        _updateUI(status: "Presença confirmada", color: Colors.green);
      } else {
        _updateUI(status: "Presença não confirmada\nErro: ${response.statusCode}", color: Colors.red);
      }
    } catch (e) {
      _updateUI(status: "Presença não confirmada\nSem conexão com servidor", color: Colors.red);
    }
  }

  void _updateUI({required String status, required Color color}) {
    if (!mounted) return;
    
    setState(() {
      _statusMessage = status;
      _backgroundColor = color;
    });

    _resetTimer?.cancel();
    _resetTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) {
        setState(() {
          _statusMessage = "Aguardando Cartão";
          _backgroundColor = Colors.grey[800]!;
          _isProcessing = false;
        });
      }
    });
  }

  void _showSettingsDialog() {
    final ipController = TextEditingController(text: _serverIp);
    final tokenController = TextEditingController(text: _refreshToken);
    final usernameController = TextEditingController(text: _username);
    final passwordController = TextEditingController(text: _password);

    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          backgroundColor: Colors.grey[900],
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16.0),
          ),
          title: Row(
            children: const [
              Icon(Icons.settings, color: Colors.blue),
              SizedBox(width: 10),
              Text(
                'Configurações da API',
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: ipController,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: 'IP do Servidor / API URL',
                    hintText: 'Ex: http://192.168.80.178:8000 ou https://suaapi.com',
                    hintStyle: TextStyle(color: Colors.grey, fontSize: 13),
                    labelStyle: TextStyle(color: Colors.grey),
                    enabledBorder: UnderlineInputBorder(
                      borderSide: BorderSide(color: Colors.grey),
                    ),
                    focusedBorder: UnderlineInputBorder(
                      borderSide: BorderSide(color: Colors.blue),
                    ),
                  ),
                ),
                const SizedBox(height: 15),
                TextField(
                  controller: usernameController,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: 'Usuário (Login/Matrícula)',
                    labelStyle: TextStyle(color: Colors.grey),
                    enabledBorder: UnderlineInputBorder(
                      borderSide: BorderSide(color: Colors.grey),
                    ),
                    focusedBorder: UnderlineInputBorder(
                      borderSide: BorderSide(color: Colors.blue),
                    ),
                  ),
                ),
                const SizedBox(height: 15),
                TextField(
                  controller: passwordController,
                  style: const TextStyle(color: Colors.white),
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Senha',
                    labelStyle: TextStyle(color: Colors.grey),
                    enabledBorder: UnderlineInputBorder(
                      borderSide: BorderSide(color: Colors.grey),
                    ),
                    focusedBorder: UnderlineInputBorder(
                      borderSide: BorderSide(color: Colors.blue),
                    ),
                  ),
                ),
                const SizedBox(height: 15),
                TextField(
                  controller: tokenController,
                  style: const TextStyle(color: Colors.white),
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Refresh Token (Opcional se usar login)',
                    labelStyle: TextStyle(color: Colors.grey),
                    enabledBorder: UnderlineInputBorder(
                      borderSide: BorderSide(color: Colors.grey),
                    ),
                    focusedBorder: UnderlineInputBorder(
                      borderSide: BorderSide(color: Colors.blue),
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancelar', style: TextStyle(color: Colors.grey)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.orange,
                foregroundColor: Colors.white,
              ),
              onPressed: () async {
                final testIp = ipController.text.trim();
                final testToken = tokenController.text.trim();
                final testUser = usernameController.text.trim();
                final testPass = passwordController.text.trim();

                if (testIp.isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Preencha o IP do servidor para testar!'),
                      backgroundColor: Colors.orange,
                    ),
                  );
                  return;
                }

                // Apenas remove a barra final se o usuário colocou
                String formattedIp = testIp;
                if (formattedIp.endsWith('/')) {
                  formattedIp = formattedIp.substring(0, formattedIp.length - 1);
                }

                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('Testando conexão em: $formattedIp'),
                      backgroundColor: Colors.grey[700],
                      duration: const Duration(seconds: 2),
                    ),
                  );
                }

                try {
                  // Se tiver usuário e senha preenchidos, testamos o login primeiro!
                  if (testUser.isNotEmpty && testPass.isNotEmpty) {
                    final loginUrl = '$formattedIp/gymnastics/token/';
                    final response = await http.post(
                      Uri.parse(loginUrl),
                      headers: {'Content-Type': 'application/json'},
                      body: jsonEncode({'username': testUser, 'password': testPass}),
                    ).timeout(const Duration(seconds: 7));

                    if (context.mounted) {
                      if (response.statusCode == 200) {
                        final data = jsonDecode(response.body);
                        final rToken = data['refresh'] ?? '';
                        if (rToken.isNotEmpty) {
                          tokenController.text = rToken; // Auto-preenche o token gerado!
                        }
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('✅ Login OK! Novo Refresh Token gerado automaticamente!'),
                            backgroundColor: Colors.green,
                            duration: Duration(seconds: 4),
                          ),
                        );
                        return;
                      } else {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('⚠️ Erro no Login: ${response.statusCode}\n${response.body}'),
                            backgroundColor: Colors.red[800],
                            duration: const Duration(seconds: 5),
                          ),
                        );
                        return;
                      }
                    }
                  }

                  // Fallback para testar apenas o Refresh Token tradicional
                  if (testToken.isEmpty) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Preencha o Refresh Token ou Usuário/Senha para testar!'),
                          backgroundColor: Colors.orange,
                        ),
                      );
                    }
                    return;
                  }

                  final testUrl = '$formattedIp/gymnastics/token/refresh/';
                  final response = await http.post(
                    Uri.parse(testUrl),
                    headers: {'Content-Type': 'application/json'},
                    body: jsonEncode({'refresh': testToken}),
                  ).timeout(const Duration(seconds: 7));

                  if (context.mounted) {
                    if (response.statusCode == 200) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('✅ Refresh Token OK! (${response.statusCode})'),
                          backgroundColor: Colors.green,
                          duration: const Duration(seconds: 4),
                        ),
                      );
                    } else {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('⚠️ Servidor respondeu: ${response.statusCode}\n${response.body}'),
                          backgroundColor: Colors.orange[800],
                          duration: const Duration(seconds: 5),
                        ),
                      );
                    }
                  }
                } catch (e) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('❌ Erro de Conexão: $e'),
                        backgroundColor: Colors.red,
                        duration: const Duration(seconds: 6),
                      ),
                    );
                  }
                }
              },
              child: const Text('Testar'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.blue,
                foregroundColor: Colors.white,
              ),
              onPressed: () async {
                final newIp = ipController.text.trim();
                final newToken = tokenController.text.trim();
                final newUser = usernameController.text.trim();
                final newPass = passwordController.text.trim();
                
                if (newIp.isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('O IP do servidor não pode ser vazio!'),
                      backgroundColor: Colors.red,
                    ),
                  );
                  return;
                }

                await _saveSettings(newIp, newToken, newUser, newPass);
                
                if (context.mounted) {
                  Navigator.pop(context);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Configurações salvas com sucesso!'),
                      backgroundColor: Colors.green,
                    ),
                  );
                }
              },
              child: const Text('Salvar'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _backgroundColor,
      body: Stack(
        children: [
          Center(
            child: Padding(
              padding: const EdgeInsets.all(24.0),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Logo com animação de pulsação
                  ScaleTransition(
                    scale: _pulseAnimation,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 15.0), // Compensa o espaço extra no arquivo da imagem
                      child: Center(
                        child: Image.asset(
                          'assets/logo.png',
                          height: 180,
                          fit: BoxFit.contain,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 40),
                  // Texto de status com animação de troca suave
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 300),
                    child: Text(
                      _statusMessage,
                      key: ValueKey(_statusMessage),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 28,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          // Botão de Configurações no canto superior direito
          Positioned(
            top: MediaQuery.of(context).padding.top + 16,
            right: 16,
            child: ClipOval(
              child: Material(
                color: Colors.transparent,
                child: IconButton(
                  icon: const Icon(Icons.settings, color: Colors.white, size: 28),
                  onPressed: _showSettingsDialog,
                  tooltip: 'Configurações',
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
