import 'package:homesync_client/features/expenses/presentation/utils/finance_localization.dart';
import 'package:homesync_client/features/expenses/presentation/utils/movement_memory.dart';

class ExpenseCategoryMatchResult {
  final bool isIncome;
  final Map<String, dynamic>? selectedCategory;

  const ExpenseCategoryMatchResult({
    required this.isIncome,
    required this.selectedCategory,
  });
}

/// Elige tipo y categoría para un título. En orden de confianza:
///
/// 1. Un movimiento anterior del hogar con el mismo título.
/// 2. Las palabras conocidas de más abajo.
/// 3. Un movimiento anterior parecido ("Veterinaria" → "Veterinaria Luna").
///
/// Un gasto solo pasa a ingreso con palabras que no dejan dudas ("sueldo",
/// "vendí"). "Regalo", "comisión" o "mercado pago" también aparecen en gastos,
/// y pasarlos a ingreso invierte el signo de la plata.
///
/// Con [canSwitchType] en false se respeta el tipo que eligió la persona. Sin
/// coincidencias devuelve [selectedCategory].
ExpenseCategoryMatchResult resolveExpenseCategoryMatch({
  required String title,
  String? description,
  required bool isIncome,
  required List<Map<String, dynamic>> expenseCategories,
  required List<Map<String, dynamic>> incomeCategories,
  required Map<String, dynamic>? selectedCategory,
  bool canSwitchType = true,
  List<LearnedMovement> memory = const [],
}) {
  Map<String, dynamic>? find(bool income, String? id) {
    if (id == null) return null;
    for (final category in income ? incomeCategories : expenseCategories) {
      if (category['id'] == id) return category;
    }
    return null;
  }

  ExpenseCategoryMatchResult? resultFor(bool income, String? id) {
    final category = find(income, id);
    if (category == null) return null;
    return ExpenseCategoryMatchResult(
      isIncome: income,
      selectedCategory: category,
    );
  }

  final unchanged = ExpenseCategoryMatchResult(
    isIncome: isIncome,
    selectedCategory: selectedCategory,
  );
  final content = normalizeFinanceToken('$title ${description ?? ''}');
  if (content.isEmpty) return unchanged;

  final learned = exactMemoryFor(memory, title, preferIncome: isIncome);
  // "Otros" no enseña nada: suele ser lo que quedó por no elegir.
  if (learned != null &&
      learned.category != 'other' &&
      (learned.isIncome == isIncome || canSwitchType)) {
    final result = resultFor(learned.isIncome, learned.category);
    if (result != null) return result;
  }

  if (isIncome) {
    final result = resultFor(true, _firstMatch(_incomeRules, content));
    if (result != null) return result;
    if (canSwitchType) {
      final expense = resultFor(false, _expenseCategoryId(content));
      if (expense != null) return expense;
    }
  } else {
    if (canSwitchType && _isClearlyIncome(content)) {
      return resultFor(true, _firstMatch(_incomeRules, content)) ??
          ExpenseCategoryMatchResult(
            isIncome: true,
            selectedCategory: find(true, 'other') ?? incomeCategories.last,
          );
    }
    final result = resultFor(false, _expenseCategoryId(content));
    if (result != null) return result;
  }

  final related = relatedMemoryFor(memory, title, isIncome: isIncome);
  return resultFor(isIncome, related?.category) ?? unchanged;
}

/// Categoría de gasto para un texto, o null si no se reconoce.
String? inferExpenseCategoryIdFromText(String text) =>
    _expenseCategoryId(normalizeFinanceToken(text));

String? _expenseCategoryId(String content) {
  // Con qué se pagó no dice en qué se gastó.
  final withoutPayment = content.replaceAll(_paymentMethods, ' ').trim();
  if (withoutPayment.isEmpty) return null;
  return _exactExpenseTitles[withoutPayment] ??
      _firstMatch(_expenseRules, withoutPayment);
}

bool _isClearlyIncome(String content) =>
    _clearIncome.hasMatch(content) && !_paidWorkers.hasMatch(content);

String? _firstMatch(List<_CategoryRule> rules, String content) {
  for (final rule in rules) {
    if (rule.pattern.hasMatch(content)) return rule.categoryId;
  }
  return null;
}

class _CategoryRule {
  _CategoryRule(this.categoryId, List<String> terms)
      : pattern = _termsPattern(terms);

  final String categoryId;
  final RegExp pattern;
}

/// Palabras completas, en singular o plural. Los textos llegan en minúscula y
/// sin tildes ([normalizeFinanceToken]), y las palabras se escriben igual.
RegExp _termsPattern(List<String> terms) => RegExp(
      '(?<![a-z0-9])(?:${terms.map(RegExp.escape).join('|')})(?:e?s)?(?![a-z0-9])',
    );

final _paymentMethods = _termsPattern(const [
  'mercado pago',
  'mercadopago',
  'tarjeta de credito',
  'tarjeta de debito',
  'con tarjeta',
]);

final _clearIncome = _termsPattern(const [
  'sueldo',
  'salario',
  'nomina',
  'haberes',
  'aguinaldo',
  'cobro',
  'transferencia cobrada',
  'vendi',
  'venta de',
  'reembolso',
  'reintegro',
  'salary',
  'paycheck',
  'refund',
]);

/// "Sueldo de la niñera" es un gasto.
final _paidWorkers = _termsPattern(const [
  'ninera',
  'empleada',
  'empleado',
  'jardinero',
  'cuidadora',
  'cuidador',
  'nanny',
]);

final _incomeRules = [
  _CategoryRule('ventas', const [
    'venta',
    'vendi',
    'cobro qr',
    'sale',
  ]),
  _CategoryRule('bonus', const [
    'aguinaldo',
    'bono',
    'bonus',
    'comision',
    'premio',
  ]),
  _CategoryRule('freelance', const [
    'freelance',
    'honorario',
    'cliente',
    'changa',
    'servicio prestado',
    'transferencia cobrada',
  ]),
  _CategoryRule('reembolso', const [
    'reembolso',
    'reintegro',
    'devolucion',
    'cashback',
    'refund',
  ]),
  _CategoryRule('gift', const ['regalo', 'sorpresa', 'obsequio', 'gift']),
  _CategoryRule('investment', const [
    'inversion',
    'plazo fijo',
    'interes',
    'rendimiento',
    'dividendo',
    'bitcoin',
    'crypto',
    'cripto',
    'usdt',
    'broker',
    'dividend',
  ]),
  _CategoryRule('salary', const [
    'sueldo',
    'salario',
    'nomina',
    'haberes',
    'cobro',
    'salary',
    'paycheck',
  ]),
  _CategoryRule('ventas', const ['mercado pago', 'mercadopago']),
];

/// Nombres que solo valen como título entero: "Día" es el supermercado, pero
/// "Regalo día de la madre" no.
const _exactExpenseTitles = {
  'dia': 'supermarket',
  'vea': 'supermarket',
  'disco': 'supermarket',
  'chino': 'supermarket',
  'compra': 'supermarket',
  'personal': 'utilities',
  'claro': 'utilities',
};

/// El orden importa: gana la primera regla que coincide, así que lo específico
/// ("alquiler de auto") va antes que lo general ("alquiler").
final _expenseRules = [
  _CategoryRule('other', const [
    'regalo',
    'obsequio',
    'sorpresa',
    'donacion',
    'gift',
  ]),
  _CategoryRule('settlement', const [
    'liquidacion de deuda',
    'liquidacion de balance',
    'liquidacion de saldo',
    'deuda hogar',
    'balance hogar',
    'ajuste hogar',
  ]),
  _CategoryRule('transport', const [
    'alquiler de auto',
    'alquiler auto',
    'seguro del auto',
    'seguro auto',
    'service del auto',
    'estacion de servicio',
    'patente',
    'vtv',
    'gas station',
    'car insurance',
  ]),
  _CategoryRule('pets', const [
    'veterinaria',
    'veterinario',
    'mascota',
    'pet shop',
    'petshop',
    'perro',
    'perra',
    'gato',
    'gata',
    'alimento balanceado',
    'piedritas',
    'vet',
  ]),
  _CategoryRule('mercadolibre', const [
    'mercadolibre',
    'mercado libre',
    'amazon',
    'aliexpress',
    'shein',
    'temu',
    'compra online',
    'compras online',
    'pedido online',
    'tienda online',
    'online shopping',
  ]),
  _CategoryRule('supermarket', const [
    'supermercado',
    'super',
    'coto',
    'carrefour',
    'jumbo',
    'changomas',
    'chango mas',
    'cooperativa obrera',
    'la anonima',
    'super dia',
    'despensa',
    'almacen',
    'verduleria',
    'carniceria',
    'panaderia',
    'fiambreria',
    'pescaderia',
    'dietetica',
    'supermarket',
    'grocery',
    'grocerie',
  ]),
  _CategoryRule('education', const [
    'colegio',
    'escuela',
    'jardin de infantes',
    'facultad',
    'universidad',
    'matricula',
    'curso',
    'utiles',
    'libreria',
    'libro',
    'clases de',
    'school',
    'tuition',
  ]),
  _CategoryRule('clothing', const [
    'ropa',
    'zapatilla',
    'zapato',
    'calzado',
    'remera',
    'pantalon',
    'campera',
    'vestido',
    'buzo',
    'indumentaria',
    'clothes',
    'shoe',
  ]),
  _CategoryRule('electronics', const [
    'notebook',
    'computadora',
    'celular nuevo',
    'auricular',
    'televisor',
    'cargador',
    'impresora',
    'electrodomestico',
    'heladera',
    'lavarropas',
    'microondas',
    'laptop',
  ]),
  _CategoryRule('health', const [
    'farmacia',
    'farmacity',
    'medico',
    'medica',
    'salud',
    'pastilla',
    'remedio',
    'medicamento',
    'consulta',
    'osde',
    'swiss medical',
    'prepaga',
    'obra social',
    'dentista',
    'dental',
    'odontologo',
    'psicologo',
    'psicologa',
    'terapia',
    'optica',
    'anteojos',
    'gimnasio',
    'gym',
    'pharmacy',
    'doctor',
    'dentist',
  ]),
  _CategoryRule('utilities', const [
    'luz',
    'electricidad',
    'agua',
    'gas',
    'internet',
    'wifi',
    'wi-fi',
    'servicio',
    'telefono',
    'celular',
    'celu',
    'metrogas',
    'naturgy',
    'camuzzi',
    'aysa',
    'edenor',
    'edesur',
    'telecentro',
    'movistar',
    'fibertel',
    'fibra',
    'personal flow',
    'electricity',
    'phone bill',
  ]),
  _CategoryRule('rent', const [
    'alquiler',
    'alquilere',
    'expensa',
    'renta',
    'consorcio',
    'inmobiliaria',
    'inmobiliario',
    'abl',
    'hipoteca',
    'cochera',
    'garage',
    'garaje',
    'plomero',
    'electricista',
    'gasista',
    'ferreteria',
    'mueble',
    'rent',
    'mortgage',
  ]),
  _CategoryRule('restaurants', const [
    'restaurante',
    'restaurant',
    'cena',
    'almuerzo',
    'desayuno',
    'brunch',
    'merienda',
    'salida',
    'comida',
    'bar',
    'cerveceria',
    'cafeteria',
    'cafe',
    'parrilla',
    'pizza',
    'hamburguesa',
    'burger',
    'empanada',
    'sushi',
    'ramen',
    'helado',
    'heladeria',
    'postre',
    'pedidosya',
    'rappi',
    'delivery',
    'take away',
    'takeaway',
    'takeout',
    'mcdonald',
    'mostaza',
    'dinner',
    'lunch',
    'breakfast',
    'coffee',
  ]),
  _CategoryRule('transport', const [
    'transporte',
    'uber',
    'cabify',
    'didi',
    'remis',
    'nafta',
    'gasolina',
    'gasoil',
    'combustible',
    'sube',
    'taxi',
    'colectivo',
    'subte',
    'tren',
    'pasaje',
    'peaje',
    'estacionamiento',
    'parking',
    'mecanico',
    'gomeria',
    'shell',
    'ypf',
    'axion',
    'bus',
    'fuel',
  ]),
  _CategoryRule('entertainment', const [
    'cine',
    'pelicula',
    'pelis',
    'teatro',
    'recital',
    'concierto',
    'juego',
    'juguete',
    'fiesta',
    'futbol',
    'show',
    'entrada',
    'museo',
    'vacaciones',
    'viaje',
    'vuelo',
    'hotel',
    'airbnb',
    'steam',
    'playstation',
    'xbox',
    'nintendo',
    'spotify',
    'netflix',
    'disney',
    'hbo',
    'prime video',
    'streaming',
    'movie',
    'vacation',
  ]),
  _CategoryRule('finanzas', const [
    'ahorro',
    'banco',
    'bancaria',
    'finanzas',
    'inversion',
    'fci',
    'fondo comun',
    'plazo fijo',
    'dolares',
    'bitcoin',
    'crypto',
    'cripto',
    'usdt',
    'broker',
    'savings',
    'investment',
  ]),
  _CategoryRule('supermarket', const [
    'compras',
    'compra del mes',
    'compra semanal',
    'mercado',
    'limpieza',
    'panales',
    'kiosco',
  ]),
];
