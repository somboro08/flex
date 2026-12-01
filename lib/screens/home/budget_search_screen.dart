import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import '../../theme/flex_theme.dart';
import '../../models/models.dart';
import '../../utils/rental_utils.dart';
import '../../repositories/listing_repository.dart';
import '../../core/data/listing_categories.dart';
import '../../shared/widgets/category_hero.dart';
import '../../shared/widgets/listing_photo.dart';
import '../../shared/widgets/skeleton.dart';

class BudgetSearchScreen extends StatefulWidget {
  const BudgetSearchScreen({super.key});

  @override
  State<BudgetSearchScreen> createState() => _BudgetSearchScreenState();
}

class _BudgetSearchScreenState extends State<BudgetSearchScreen> {
  final _budgetController = TextEditingController();
  final _scrollController = ScrollController();
  final _formKey = GlobalKey();
  final _resultsKey = GlobalKey();
  int? _budget;
  bool _hasSearched = false;
  bool _isLoading = false;

  final _listingRepo = ListingRepository();
  List<Listing> _results = [];

  @override
  void dispose() {
    _budgetController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _handleSeeOffer() {
    final key = _hasSearched ? _resultsKey : _formKey;
    final context = key.currentContext;
    if (context == null) return;
    Scrollable.ensureVisible(
      context,
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeInOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? FlexColors.neutral900 : FlexColors.neutral50;
    final cardColor = isDark ? FlexColors.neutral800 : Colors.white;
    final results = _results;

    return Scaffold(
      backgroundColor: bgColor,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        systemOverlayStyle: SystemUiOverlayStyle.light,
        leading: const BackButton(color: Colors.white),
        flexibleSpace: IgnorePointer(
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withValues(alpha: 0.45),
                  Colors.transparent,
                ],
              ),
            ),
          ),
        ),
      ),
      body: RefreshIndicator(
        onRefresh: _search,
        color: FlexColors.primary500,
        child: SingleChildScrollView(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CategoryHero(
                title: ListingCategories.budget.label,
                subtitle: ListingCategories.budget.heroSubtitle,
                imageUrl: ListingCategories.budget.imageUrl,
                icon: ListingCategories.budget.icon,
                height: 300,
                badgeText: _hasSearched
                    ? '${_results.length} offre${_results.length > 1 ? 's' : ''}'
                    : null,
                onButtonPressed: _handleSeeOffer,
              ),
              Padding(
                key: _formKey,
                padding: const EdgeInsets.all(FlexSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(FlexRadius.lg),
                gradient: const LinearGradient(colors: [FlexColors.primary500, FlexColors.primary600]),
              ),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: CustomPaint(
                      painter: GeometricBackgroundPainter(color: Colors.white, opacity: 0.06),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(FlexSpacing.lg),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Quel est votre budget ?', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 4),
                        Text('Trouvez les logements adaptés à votre budget', style: TextStyle(color: Colors.white.withValues(alpha: 0.7), fontSize: 13)),
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            Expanded(
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 14),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Row(
                                  children: [
                                    Text('FCFA', style: TextStyle(color: Colors.white.withValues(alpha: 0.6), fontWeight: FontWeight.w600, fontSize: 13)),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: TextField(
                                        controller: _budgetController,
                                        keyboardType: TextInputType.number,
                                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                                        style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600),
                                        decoration: InputDecoration(
                                          hintText: 'ex: 15000',
                                          hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.4), fontSize: 16),
                                          border: InputBorder.none,
                                          enabledBorder: InputBorder.none,
                                          focusedBorder: InputBorder.none,
                                          isDense: true,
                                          contentPadding: const EdgeInsets.symmetric(vertical: 14),
                                        ),
                                        onSubmitted: (_) => _search(),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            GestureDetector(
                              onTap: _search,
                              child: Container(
                                width: 48, height: 48,
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: const Icon(Icons.search_rounded, color: FlexColors.primary500, size: 22),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            _BudgetChip('5000', () => _setBudget(5000)),
                            const SizedBox(width: 6),
                            _BudgetChip('10 000', () => _setBudget(10000)),
                            const SizedBox(width: 6),
                            _BudgetChip('15 000', () => _setBudget(15000)),
                            const SizedBox(width: 6),
                            _BudgetChip('25 000', () => _setBudget(25000)),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (_hasSearched) ...[
              const SizedBox(height: 20),
              Row(
                key: _resultsKey,
                children: [
                  Text('${results.length} résultat(s)', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15, color: isDark ? FlexColors.neutral0 : FlexColors.neutral800)),
                  const Spacer(),
                  Text('Budget max: ${RentalUtils.formatFCFA(_budget!.toDouble())}', style: TextStyle(fontSize: 12, color: FlexColors.primary500, fontWeight: FontWeight.w500)),
                ],
              ),
              const SizedBox(height: 12),
              if (_isLoading)
                Column(
                  children: List.generate(
                    3,
                    (_) => const ListingTileSkeleton(),
                  ),
                )
              else if (results.isEmpty)
                Container(
                  padding: const EdgeInsets.all(32),
                  alignment: Alignment.center,
                  child: Column(
                    children: [
                      Icon(Icons.search_off_rounded, size: 48, color: FlexColors.neutral300),
                      const SizedBox(height: 12),
                      Text('Aucun logement trouvé', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: FlexColors.neutral400)),
                      Text('Essayez d\'augmenter votre budget', style: TextStyle(color: FlexColors.neutral400)),
                    ],
                  ),
                )
              else
                ...results.map((l) => _buildResultCard(l, isDark, cardColor)),
            ],
          ],
        ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _search() async {
    final v = int.tryParse(_budgetController.text);
    if (v == null || v <= 0) return;

    final cached = _listingRepo.peekListings(prixMax: v.toDouble());
    if (cached != null) {
      final sorted = List<Listing>.from(cached)
        ..sort((a, b) => a.prixParNuit.compareTo(b.prixParNuit));
      setState(() {
        _budget = v;
        _hasSearched = true;
        _results = sorted;
        _isLoading = false;
      });
      if (_listingRepo.hasFreshListings(prixMax: v.toDouble())) return;
    } else {
      setState(() {
        _budget = v;
        _hasSearched = true;
        _isLoading = true;
      });
    }

    try {
      final listings = await _listingRepo.getListings(prixMax: v.toDouble());
      final sorted = List<Listing>.from(listings)
        ..sort((a, b) => a.prixParNuit.compareTo(b.prixParNuit));
      if (!mounted) return;
      setState(() {
        _results = sorted;
        _isLoading = false;
      });
    } catch (e) {
      debugPrint('Error loading budget listings: $e');
      if (!mounted) return;
      setState(() {
        // On conserve les résultats déjà affichés le cas échéant.
        _isLoading = false;
      });
    }
  }

  void _setBudget(int amount) {
    _budgetController.text = amount.toString();
    _search();
  }

  Widget _BudgetChip(String label, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text('$label FCFA', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w500)),
      ),
    );
  }

  Widget _buildResultCard(Listing listing, bool isDark, Color cardColor) {
    return GestureDetector(
      onTap: () => context.push('/listing/${listing.id}', extra: listing),
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: cardColor,
          borderRadius: BorderRadius.circular(FlexRadius.lg),
          border: Border.all(color: isDark ? FlexColors.neutral700 : FlexColors.neutral200),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 64,
                height: 64,
                child: ListingPhoto(listing: listing),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(listing.titre, style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13), maxLines: 1, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 2),
                  Text('${listing.ville} · ${listing.quartier}', style: TextStyle(fontSize: 11, color: FlexColors.neutral500)),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Text('${listing.prixParNuit.toInt()} FCFA', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: FlexColors.primary500)),
                      const Text('/nuit', style: TextStyle(fontSize: 10, color: FlexColors.neutral400)),
                      const SizedBox(width: 8),
                      if (listing.isCertified)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(color: FlexColors.certified.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(8)),
                          child: Text('Certifié', style: TextStyle(fontSize: 9, color: FlexColors.certified, fontWeight: FontWeight.w500)),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: FlexColors.neutral400, size: 20),
          ],
        ),
      ),
    );
  }
}
