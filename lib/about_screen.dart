import 'package:material_ui/material_ui.dart';

// Complexus Limited additions: branded About and open-source licence access.
class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('About')),
    body: ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Icon(
          Icons.location_searching,
          size: 56,
          color: Theme.of(context).colorScheme.primary,
        ),
        const SizedBox(height: 16),
        Text(
          'Complexus Client',
          style: Theme.of(context).textTheme.headlineSmall,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 4),
        Text(
          'Monitor What Matters',
          style: Theme.of(context).textTheme.titleMedium,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 20),
        const Text(
          'Complexus Client is based on the open-source Traccar Client and retains its GPS tracking functionality. Complexus modifications add B10 emergency beacon registration and SOS reporting.',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 20),
        const Text(
          'The app icon is the original Traccar Client artwork; it is retained pending approved Complexus brand assets.',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed:
              () => showLicensePage(
                context: context,
                applicationName: 'Complexus Client',
                applicationLegalese:
                    'Complexus modifications to Traccar Client. Original Traccar Client and third-party notices are retained.',
              ),
          icon: const Icon(Icons.description_outlined),
          label: const Text('Open-Source Licences'),
        ),
      ],
    ),
  );
}
