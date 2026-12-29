// Build packages/shared first. Swift reads the same wire shapes as the web app.
// Run with --check to fail on a contract change. No household data is involved.
import { createRequire } from 'node:module';
import { readFileSync, writeFileSync } from 'node:fs';
import * as contracts from '../../../packages/shared/dist/index.js';

const require = createRequire(new URL('../../../packages/shared/package.json', import.meta.url));
const { z } = require('zod');
const output = new URL('../HearthCompanion/Household/Wire.swift', import.meta.url);
const models = new Map();
const shapes = new Map();
const generated = new Map();
const keywords = new Set(
  'default repeat class operator protocol let var case private public extension switch import descriptionType enum as is in for break defer return typealias internal associatedtype some self'.split(
    ' ',
  ),
);
const escape = (name) => (keywords.has(name) ? '\x60' + name + '\x60' : name);
function shape(value) {
  if (Array.isArray(value.type) && value.type.includes('null'))
    return '?' + shape({ ...value, type: value.type.find((t) => t !== 'null') });
  if (value.anyOf?.some((v) => v.type === 'null'))
    return '?' + shape(value.anyOf.find((v) => v.type !== 'null'));
  if (value.type === 'array') return '[' + shape(value.items) + ']';
  if (value.type === 'object')
    return (
      '{' +
      Object.entries(value.properties)
        .map(([key, field]) => key + (value.required?.includes(key) ? ':' : '?:') + shape(field))
        .join(',') +
      '}'
    );
  return value.type;
}
for (const [name, model] of Object.entries(contracts)) {
  if (!name.endsWith('Schema')) continue;
  const id = name.slice(0, -6);
  const value = z.toJSONSchema(model, { io: 'output', unrepresentable: 'any' });
  if (
    value.type !== 'object' ||
    !value.properties ||
    (/Passkey|Ceremony|Verification|RecoveryCode/.test(id) &&
      !['PasskeyAuthStatus', 'PasskeySession'].includes(id))
  )
    continue;
  models.set(id, value);
  if (!shapes.has(shape(value)) || id.length < shapes.get(shape(value)).length)
    shapes.set(shape(value), id);
}
const claim = z.toJSONSchema(contracts.PhoneInvitationClaimSchema);
models.set(
  'PhoneCodeClaim',
  claim.anyOf.find((s) => s.properties.code),
);
models.set(
  'PhoneQRClaim',
  claim.anyOf.find((s) => s.properties.invitationSecret),
);

function typeName(value, parent) {
  if (Array.isArray(value.type) && value.type.includes('null'))
    return typeName({ ...value, type: value.type.find((t) => t !== 'null') }, parent) + '?';
  if (value.anyOf?.some((v) => v.type === 'null'))
    return (
      typeName(
        value.anyOf.find((v) => v.type !== 'null'),
        parent,
      ) + '?'
    );
  if (value.type === 'array') return '[' + typeName(value.items, parent + 'Item') + ']';
  if (value.type === 'object') {
    const name = shapes.get(shape(value)) ?? parent;
    emit(name, value);
    return name;
  }
  const result = { integer: 'Int', number: 'Double', string: 'String', boolean: 'Bool' }[
    value.type
  ];
  if (!result)
    throw new Error(
      'Cannot represent schema for ' + parent + ' ' + JSON.stringify(value).slice(0, 150),
    );
  return result;
}
function emit(name, schema = models.get(name)) {
  if (generated.has(name)) return;
  if (!schema?.properties) throw new Error('Missing object ' + name);
  const fields = Object.entries(schema.properties).map(([key, value]) => {
    const type = typeName(value, name + key[0].toUpperCase() + key.slice(1));
    if (!/^[a-zA-Z_][a-zA-Z0-9_]*$/.test(key)) throw new Error('Invalid key ' + key);
    const optional = !schema.required?.includes(key);
    return {
      key: escape(key),
      type: type + (optional && !type.endsWith('?') ? '?' : ''),
      optional,
    };
  });
  const identifiable = fields.some((f) => f.key === 'id' && ['String', 'Int'].includes(f.type));
  const lines = [
    '    struct ' +
      name +
      ': Codable, Hashable, Sendable' +
      (identifiable ? ', Identifiable' : '') +
      ' {',
  ];
  for (const f of fields)
    lines.push('        var ' + f.key + ': ' + f.type + (f.optional ? ' = nil' : ''));
  // A schema-required nullable field must be encoded as null, never omitted by Codable.
  if (fields.some((f) => !f.optional && f.type.endsWith('?'))) {
    lines.push(
      '',
      '        func encode(to encoder: Encoder) throws {',
      '            var box = encoder.container(keyedBy: CodingKeys.self)',
    );
    for (const f of fields)
      lines.push(
        '            try box.' +
          (f.optional ? 'encodeIfPresent' : 'encode') +
          '(' +
          f.key +
          ', forKey: .' +
          f.key +
          ')',
      );
    lines.push('        }');
  }
  lines.push('    }');
  generated.set(name, lines.join('\n'));
}
const roots = [
  'RuntimeContext',
  'PasskeyAuthStatus',
  'PasskeySession',
  'PhoneCodeClaim',
  'PhoneQRClaim',
  'OwnerPhoneClaim',
  'PhoneRecoveryClaim',
  'PhoneCommand',
  'PhoneInvitationState',
  'PhoneConnections',
  'PhoneInvitationCreate',
  'PhoneInvitationReveal',
  'PhoneRecoverySummary',
  'PhoneRecoveryCardReveal',
  'PhoneRecoveryPolicyCommand',
  'AdminOverview',
  'ActivityFeed',
  'SystemStatus',
  'ApplianceUpdateStatus',
  'InstallApplianceUpdateRequest',
  'CommandRequest',
  'UpdateHouseholdRequest',
  'UpdateMemberRequest',
  'UpdateMemberAvatarRequest',
  'ApprovePairingRequest',
  'ModulesConfiguration',
  'UpdateModuleRequest',
  'TodaySummary',
  'TodayConfiguration',
  'UpdateTodaySectionsRequest',
  'CreateHouseholdNoticeRequest',
  'WeekSchedule',
  'MonthSchedule',
  'WeatherForecast',
  'WeatherLocation',
  'WeatherLocationSearchRequest',
  'WeatherLocationSearchResults',
  'WeatherLocationTestRequest',
  'WeatherLocationTestResult',
  'SaveWeatherLocationRequest',
  'IndoorClimate',
  'IndoorSettings',
  'IndoorDiscovery',
  'IndoorTest',
  'SaveIndoorSettings',
  'ChoreList',
  'ChoreOccurrenceDetail',
  'ChoreTemplateList',
  'ChoreExceptionRequest',
  'ChoreReassignmentRequest',
  'CreateChoreTemplateRequest',
  'ReorderChoreTemplatesRequest',
  'RestoreChoreTemplateRequest',
  'CompletionReversalRequest',
  'PocketMoneyOverview',
  'UpdatePocketMoneySettingsRequest',
  'RecordPocketMoneyPaymentRequest',
  'VoidPocketMoneyPaymentRequest',
  'ReminderOverview',
  'CreateReminderRequest',
  'UpdateReminderRequest',
  'SetReminderCompletionRequest',
  'MorningOverview',
  'MorningSettings',
  'SetMorningCompletion',
  'UpdateMorningProfiles',
  'HouseholdLists',
  'HouseholdListSettings',
  'CreateHouseholdListRequest',
  'AddListItemRequest',
  'ReorderHouseholdListsRequest',
  'ReorderListItemsRequest',
  'MealPlan',
  'SavedMealLibrary',
  'CreateSavedMealRequest',
  'CopyMealPlanWeekRequest',
  'ClearMealPlanWeekRequest',
  'UpsertMealPlanRequest',
  'UpdateMealPlanWeekRequest',
  'HomeStatus',
  'HomeActionResult',
  'ExecuteHomeActionRequest',
  'PhotoGallery',
  'PhotoSourceSummary',
  'PhotoSourceIndexStatus',
  'UpdatePhotoCurationRequest',
  'PhotoCompanionApproval',
  'PhotoCompanionDevice',
  'CalendarConnectionSettings',
  'CalendarConnectionTestResult',
  'SaveCalendarConnectionRequest',
  'UpdateCalendarMappingsRequest',
  'HomeAssistantConnectionSettings',
  'HomeAssistantConnectionTestRequest',
  'HomeAssistantConnectionTestResult',
  'SaveHomeAssistantConnectionRequest',
  'BridgeConnection',
  'BridgePairingApproval',
  'BridgePairingApprovalResult',
  'NbaOverview',
  'NbaSettings',
  'UpdateNbaSettings',
  'NbaGameDetail',
  'FitnessOverview',
  'FitnessSettings',
  'UpdateFitnessSettings',
  'SetFitnessCompletion',
  'FitnessLibrary',
  'SaveFitnessLibraryExercise',
  'FitnessLibraryCommand',
  'GameCatalogue',
  'WordGroupsPuzzle',
  'WordGuessCatalogue',
];
for (const name of roots) emit(name);
const header =
  '// Generated by Tools/household-models.mjs from @hearth/shared. Do not edit.\n// swift-format-ignore-file\n\nenum Wire {\n';
const teams = [
  '    struct Club: Hashable, Identifiable, Sendable {',
  '        let id: String',
  '        let name: String',
  '        let shortName: String',
  '        let color: String',
  '    }',
  '    static let clubs: [Club] = [',
  ...contracts.NBA_TEAMS.map(
    ([id, name, shortName]) =>
      '        Club(id: ' +
      JSON.stringify(id) +
      ', name: ' +
      JSON.stringify(name) +
      ', shortName: ' +
      JSON.stringify(shortName) +
      ', color: ' +
      JSON.stringify(contracts.NBA_TEAM_COLOURS[id]) +
      '),',
  ),
  '    ]',
  '',
].join('\n');
const content =
  header +
  teams +
  [...generated.keys()]
    .sort()
    .map((k) => generated.get(k))
    .join('\n\n') +
  '\n}\n';
if (process.argv.includes('--check')) {
  if (readFileSync(output, 'utf8') !== content)
    throw new Error('Regenerate the native contract after building @hearth/shared.');
} else writeFileSync(output, content);
console.log('Verified ' + generated.size + ' Swift models from @hearth/shared.');
