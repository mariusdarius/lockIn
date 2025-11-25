import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/services.dart';

class AddTaskTab extends StatefulWidget {
  final CollectionReference<Map<String, dynamic>> tasksRef;
  const AddTaskTab({super.key, required this.tasksRef});

  @override
  State<AddTaskTab> createState() => _AddTaskTabState();
}

class _AddTaskTabState extends State<AddTaskTab> {
  final _formKey = GlobalKey<FormState>();
  final _titleCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _durationCtrl = TextEditingController();
  String? _difficulty;

  
  double? _parseHours(String raw) {
    final s = raw.trim().replaceAll(',', '.');
    return double.tryParse(s);
  }

  bool get _isValid {
    if (_difficulty == null) return false;
    if (_titleCtrl.text.trim().isEmpty) return false;
    if (_descCtrl.text.trim().isEmpty) return false;

    final d = _parseHours(_durationCtrl.text);
    if (d == null || d <= 0) return false;
    return true;
  }

  Future<void> _handleSubmit() async {
    if (!_formKey.currentState!.validate() || !_isValid) return;

    final hours = _parseHours(_durationCtrl.text)!;

    final task = {
      'title': _titleCtrl.text.trim(),
      'description': _descCtrl.text.trim(),
      'durationHours': hours,
      'difficulty': _difficulty!,
      'done': false,
      'updatedAt': FieldValue.serverTimestamp(),
    };

    await widget.tasksRef.add(task);

    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('Quest "${task['title']}" added!')));
    DefaultTabController.of(context).animateTo(0);

    _formKey.currentState?.reset();
    _titleCtrl.clear();
    _descCtrl.clear();
    _durationCtrl.clear();
    setState(() => _difficulty = null);
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _descCtrl.dispose();
    _durationCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Form(
      key: _formKey,
      onChanged: () => setState(() {}),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            TextFormField(
              controller: _titleCtrl,
              decoration: const InputDecoration(
                labelText: 'Title',
                hintText: 'e.g. Do the laundry',
                border: OutlineInputBorder(),
              ),
              validator: (v) => (v == null || v.trim().isEmpty) ? 'Required' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _descCtrl,
              decoration: const InputDecoration(
                labelText: 'Description',
                hintText: 'Details...',
                border: OutlineInputBorder(),
              ),
              maxLines: 3,
              validator: (v) => (v == null || v.trim().isEmpty) ? 'Required' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _durationCtrl,
              decoration: const InputDecoration(
                labelText: 'Duration (hours)',
                hintText: 'e.g. 1 or 1.5',
                border: OutlineInputBorder(),
              ),
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              
              inputFormatters: [
                FilteringTextInputFormatter.allow(
                  RegExp(r'^\d{0,}([.,]\d{0,1})?$'),
                ),
              ],
              validator: (v) {
                final text = (v ?? '').trim();
                
                final ok = RegExp(r'^\d+([.,]\d{1})?$').hasMatch(text) ||
                           RegExp(r'^\d+$').hasMatch(text);
                if (!ok) return 'Only whole numbers or one decimal place allowed.';
                final d = _parseHours(text);
                if (d == null || d <= 0) return 'Enter a number > 0';
                return null;
              },
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: _difficulty,
              decoration: const InputDecoration(
                labelText: 'Difficulty',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(value: 'A', child: Text('A – very hard')),
                DropdownMenuItem(value: 'B', child: Text('B – hard')),
                DropdownMenuItem(value: 'C', child: Text('C – medium')),
                DropdownMenuItem(value: 'D', child: Text('D – easy')),
              ],
              onChanged: (v) => setState(() => _difficulty = v),
              validator: (v) => v == null ? 'Please choose' : null,
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _isValid ? _handleSubmit : null,
                child: const Text('Add Quest'),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '',
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}
